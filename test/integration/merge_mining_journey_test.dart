// The journey prints its complete evidence before any pacing assertion so an
// early band failure cannot hide the other gates in the CI log.
// ignore_for_file: avoid_print

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_controller.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_progression_views.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/star_map_view.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/site_mining_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/mining_grid_fixtures.dart';

class TestClock {
  TestClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration duration) {
    now = now.add(duration);
  }
}

Future<void> expectAction(
  String label,
  Future<MiningActionResult> action,
) async {
  final result = await action;
  expect(result.isSuccess, isTrue, reason: '$label failed: ${result.message}');
}

int _compareCells(MiningGridCell a, MiningGridCell b) {
  final row = a.y.compareTo(b.y);
  return row != 0 ? row : a.x.compareTo(b.x);
}

/// One purchase the player could make: what it costs, the cash per visit it
/// adds, and how to buy it through public actions.
typedef _Investment = ({
  String label,
  int cost,
  double gain,
  Future<void> Function() buy,
});

/// The policy's one selection rule. First enumeration wins a tie; the
/// cost/gain bound is strict.
_Investment? _bestInvestment(
  List<_Investment> options, {
  required int cash,
  required double visitsLeft,
}) {
  _Investment? best;
  for (final option in options) {
    if (option.gain <= 0 || option.cost > cash) continue;
    if (option.cost / option.gain >= visitsLeft) continue;
    if (best == null || option.gain / option.cost > best.gain / best.cost) {
      best = option;
    }
  }
  return best;
}

typedef _PlannedRig = ({
  int rigIndex,
  RigTier tier,
  MiningGridCell cell,
  bool working,
});

class _CountingMiningSaveRepository extends MiningSaveRepository {
  _CountingMiningSaveRepository({super.content});

  int saves = 0;

  @override
  Future<void> save(MiningSave state) async {
    saves++;
    await super.save(state);
  }
}

/// Records the active planet's persisted dock after every controller save.
/// Reassignment must never hold more than the one mover (plus a displaced
/// occupant in an actual blocker) at once.
class _DockRecordingRepository extends MiningSaveRepository {
  _DockRecordingRepository({super.content});

  final List<List<RigTier>> dockSnapshots = [];
  final List<Map<DockBayId, RigTier>> dockBaySnapshots = [];

  @override
  Future<void> save(MiningSave state) async {
    final bays = <DockBayId, RigTier>{
      for (final bay in DockBayId.values)
        if (state.docks[state.activePlanetId]![bay] case final tier?) bay: tier,
    };
    dockBaySnapshots.add(bays);
    dockSnapshots.add(bays.values.toList());
    await super.save(state);
  }
}

/// A returning player driven only through public controller actions and the
/// frozen HPA-1244 policy in design §5.
///
/// One visit advances the clock by exactly [step], refreshes, sells every
/// unlocked planet's cargo in one sale, buys affordable progression, reassigns
/// the existing crews with real recall/deploy, then makes discretionary
/// income-payback purchases. No action between those steps advances the clock.
class JourneyPlayer {
  JourneyPlayer(this.controller, this.clock, this.content, {this.run = 1});

  final MiningController controller;
  final TestClock clock;
  final MiningContentRegistry content;
  final int run;

  Duration step = const Duration(minutes: 1);
  int visits = 0;

  /// How many times [_reassignAll] ran on this player: a return must sweep
  /// the existing crew exactly once, even when a second sweep would be a
  /// silent no-op that no save count could catch.
  int sweeps = 0;
  int lastSaleRevenue = 0;
  final List<String> purchases = [];
  final List<String> milestones = [];
  final List<String> targets = [];
  String? _lastTarget;

  void Function()? onRefreshed;
  void Function(MiningPlanetDefinition planet)? onBeforePlanetUnlock;
  void Function(MiningPlanetId planet)? onPlanetStarted;
  void Function(MiningPlanetId planet)? onPlanetMastered;
  void Function(MiningSiteId site)? onSiteCommissioned;

  MiningSave get state => controller.state;
  int get cash => state.cash;

  Iterable<MiningSiteId> get commissioned => state.sites.entries
      .where((entry) => entry.value.commissioned)
      .map((entry) => entry.key);

  String _t() => clock.now.toIso8601String();

  /// The newest unlocked planet is the only phase still being progressed.
  MiningPlanetId get frontier {
    var result = MiningPlanetId.homeworld;
    for (final id in MiningPlanetId.values) {
      if (state.unlockedPlanetIds.contains(id)) result = id;
    }
    return result;
  }

  Future<void> travel(MiningPlanetId planet) async {
    if (state.activePlanetId == planet) return;
    await expectAction(
      'travel to ${planet.name}',
      controller.switchPlanet(planet),
    );
  }

  Future<void> _restoreFrontier() async {
    final planet = frontier;
    if (state.activePlanetId != planet) {
      await expectAction(
        'return to ${planet.name}',
        controller.switchPlanet(planet),
      );
    }
  }

  Future<MiningActionResult> deploy(
    DockBayId bay,
    MiningSiteId siteId,
    MiningGridCell cell,
  ) async {
    final definition = content.site(siteId);
    final planetId = content.planetForSite(siteId);
    final planet = content.planet(planetId);
    final beforeCommissioned = state.sites[siteId]!.commissioned;
    final wasMastered = content.isPlanetMastered(planetId, commissioned);
    final cashBefore = state.cash;
    final result = await controller.deployRig(bay, siteId, cell);
    expect(
      result.isSuccess,
      isTrue,
      reason: 'deploy $bay to ${definition.name} at $cell: ${result.message}',
    );
    final afterCommissioned = state.sites[siteId]!.commissioned;
    if (beforeCommissioned) {
      expect(
        afterCommissioned,
        isTrue,
        reason: '${definition.name} never loses commissioning',
      );
    } else {
      final target = uniqueAdjacentDeposit(
        deposits: definition.deposits,
        cell: cell,
      );
      expect(target, isNotNull, reason: '${definition.name} deploy target');
      expect(
        afterCommissioned,
        bandForDeposit(target!) == MiningBand.motherlode,
        reason:
            '${definition.name} commissions only on Motherlode arrival, not '
            'at $cell',
      );
    }
    if (!beforeCommissioned && afterCommissioned) {
      milestones.add('COMMISSIONED ${definition.name}');
      debugPrint(
        'COMMISSION run=$run visit=$visits step=${step.inMinutes}m '
        't=${_t()} site=${definition.name} cell=$cell',
      );
      onSiteCommissioned?.call(siteId);
    }

    // Derive the mastery metadata from the real state transition, not from
    // whatever the result happens to report.
    final isMastered = content.isPlanetMastered(planetId, commissioned);
    final didMaster = !wasMastered && isMastered;
    expect(
      result.masteredPlanetId,
      didMaster ? planetId : isNull,
      reason:
          '${planet.name} mastery metadata must match the real '
          'before/after transition',
    );
    if (didMaster) {
      expect(
        result.message,
        planet.masteryRewardCash > 0
            ? '${planet.name.split(' ').first} mastered — '
                  '+${formatMiningCash(planet.masteryRewardCash)} cash.'
            : isNull,
        reason: '${planet.name} mastery reward message',
      );
      expect(
        state.cash,
        cashBefore + planet.masteryRewardCash,
        reason: '${planet.name} mastery is the only cash change',
      );
      milestones.add('MASTERED ${planet.name}');
      debugPrint(
        'MASTERY run=$run visit=$visits step=${step.inMinutes}m t=${_t()} '
        'planet=${planet.name} reward=${planet.masteryRewardCash} '
        'cash=$cashBefore->${state.cash}',
      );
      onPlanetMastered?.call(planetId);
    } else {
      expect(
        result.message,
        isNull,
        reason: 'a non-mastery deploy on ${definition.name}',
      );
      expect(state.cash, cashBefore, reason: 'deploy costs no cash');
    }
    return result;
  }

  Future<DockBayId> _spawn(RigTier tier) async {
    final spawn = await controller.spawnRig(tier: tier);
    expect(
      spawn.isSuccess,
      isTrue,
      reason: 'spawn ${tier.name}: ${spawn.message}',
    );
    return spawn.dockBayId!;
  }

  Future<void> visit() async {
    clock.advance(step);
    visits++;
    controller.refresh();
    onRefreshed?.call();
    final cargo = state.storedCargoAcrossUnlockedPlanets(content);
    if (cargo > 0) {
      final sale = await controller.sellAllCargo();
      expect(sale.isSuccess, isTrue, reason: 'sell all cargo: ${sale.message}');
      lastSaleRevenue = sale.revenue ?? 0;
    } else {
      lastSaleRevenue = 0;
    }
    _noteTarget();
    await _applyProgression();
    await _reassignAll();
    // Reassignment can reach a mastery that switches the cash target to the
    // next planet. Unlock it before discretionary buys, as §5 states. Only
    // crews created by this second pass are realized; the existing crews
    // already had their one sweep this return.
    final newSites = await _applyProgression();
    for (final siteId in newSites) {
      await _realize(content.site(siteId));
    }
    _noteTarget();
    if (content.isPlanetMastered(content.finalPlanetId, commissioned)) {
      await _restoreFrontier();
      return;
    }
    await _buyDiscretionary();
    await _restoreFrontier();
    _noteTarget();
  }

  /// Visits until [done] holds, failing with the policy diagnostic when the
  /// bounded guard runs out.
  Future<void> playUntil(
    bool Function() done, {
    required String phase,
    int maxVisits = 300,
  }) async {
    final started = visits;
    while (!done()) {
      if (visits - started >= maxVisits) {
        fail(
          'playUntil phase "$phase" did not finish after $maxVisits visits '
          'of ${step.inMinutes} minutes (total visits=$visits, cash=$cash, '
          'active=${state.activePlanetId.name}, frontier=${frontier.name}, '
          'income=${_incomePerVisit().toStringAsFixed(2)}, '
          'target=${_targetLabel()}, purchases=${purchases.length})',
        );
      }
      await visit();
    }
    debugPrint(
      'PHASE run=$run phase="$phase" elapsedVisits=${visits - started} '
      'totalVisits=$visits t=${_t()}',
    );
  }

  String _targetLabel() {
    if (content.isPlanetMastered(content.finalPlanetId, commissioned)) {
      return 'complete';
    }
    return _progressionTarget()?.label ?? 'mastery-wait';
  }

  void _noteTarget() {
    final target = _progressionTarget();
    final complete = content.isPlanetMastered(
      content.finalPlanetId,
      commissioned,
    );
    final label = complete ? 'complete' : target?.label ?? 'mastery-wait';
    final ready = target != null && cash >= target.cost;
    // The frontier key keeps each planet's mastery-wait target/horizon in the
    // log instead of deduplicating them behind Homeworld's identical label.
    // Readiness is part of the key so the same target logs once when it
    // becomes affordable at the actual purchase boundary; unaffordable
    // visits keep the same key and stay silent.
    final key = '${frontier.name}|$label|ready=$ready';
    if (key == _lastTarget) return;
    _lastTarget = key;
    final income = _incomePerVisit();
    final horizon = complete
        ? 'complete'
        : target == null
        ? 'horizon=8'
        : cash >= target.cost
        ? 'ready cashTarget=${target.cost}'
        : 'cashTarget=${target.cost} '
              'visitsLeft=${income <= 0 ? 'inf' : ((target.cost - cash) / income).toStringAsFixed(2)}';
    final line =
        'TARGET run=$run visit=$visits step=${step.inMinutes}m t=${_t()} '
        'frontier=${frontier.name} label="$label" $horizon cash=$cash '
        'income=${income.toStringAsFixed(2)}';
    targets.add(line);
    debugPrint(line);
  }

  ({String label, int cost, Future<MiningSiteId?> Function() run})?
  _progressionTarget() {
    final planetId = frontier;
    final planet = content.planet(planetId);
    final nextPlanetId = planetId.index + 1 < MiningPlanetId.values.length
        ? MiningPlanetId.values[planetId.index + 1]
        : null;
    final mastered = content.isPlanetMastered(planetId, commissioned);

    if (!mastered) {
      for (final site in planet.sites) {
        final progress = state.sites[site.id]!;
        if (!progress.isBuilt) {
          final cost =
              _missingSurveyingCost(site.requiredSurveyingLevel) +
              site.surveyCost +
              site.buildCost +
              planet.rigSpawnCost;
          return (
            label: '${planet.name} ${site.name} entry',
            cost: cost,
            run: () => _enterSite(site),
          );
        }
        if (progress.rigPlacements.isEmpty) {
          return (
            label: '${planet.name} ${site.name} provision',
            cost: planet.rigSpawnCost,
            run: () => _provision(site),
          );
        }
      }
      // Everything is provisioned and the next planet's required Surveying
      // is the remaining cash target. An unmastered but fully provisioned
      // frontier has no cash target: §5's fixed eight-visit fallback applies.
      final required = nextPlanetId == null
          ? 0
          : content.planet(nextPlanetId).unlockRequiredSurveyingLevel;
      if (state.technology.surveying < required) {
        return _surveyingTarget(planet.name);
      }
      return null;
    }

    if (nextPlanetId == null) return null;
    final next = content.planet(nextPlanetId);
    if (state.technology.surveying < next.unlockRequiredSurveyingLevel) {
      return _surveyingTarget(next.name);
    }
    return (
      label: 'Unlock ${next.name}',
      cost: next.surveyCost + next.unlockCashCost,
      run: () => _unlockPlanet(next),
    );
  }

  ({String label, int cost, Future<MiningSiteId?> Function() run})
  _surveyingTarget(String neededFor) {
    final level = state.technology.surveying;
    return (
      label: '$neededFor Surveying ${level + 1}',
      cost: MiningContentRegistry.technologyCosts[level],
      run: _researchSurveying,
    );
  }

  int _missingSurveyingCost(int required) {
    var total = 0;
    for (var level = state.technology.surveying; level < required; level++) {
      total += MiningContentRegistry.technologyCosts[level];
    }
    return total;
  }

  /// Runs every affordable progression action and returns the sites whose
  /// crews were created by it. The caller sweeps existing crews only once;
  /// these new sites are the only ones it realizes after the pass.
  Future<Set<MiningSiteId>> _applyProgression() async {
    final newSites = <MiningSiteId>{};
    for (var guard = 0; guard < 24; guard++) {
      final target = _progressionTarget();
      if (target == null || cash < target.cost) return newSites;
      _noteTarget();
      final before = cash;
      debugPrint(
        'PROGRESS run=$run visit=$visits step=${step.inMinutes}m t=${_t()} '
        'label="${target.label}" cost=${target.cost} cash=$before',
      );
      final site = await target.run();
      if (site != null) newSites.add(site);
      if (cash >= before) {
        fail('Progression "${target.label}" did not spend cash.');
      }
    }
    fail('Progression did not settle after 24 affordable actions.');
  }

  Future<MiningSiteId?> _enterSite(MiningSiteDefinition site) async {
    while (state.technology.surveying < site.requiredSurveyingLevel) {
      await _researchSurveying();
    }
    await expectAction('survey ${site.name}', controller.surveySite(site.id));
    await expectAction('build ${site.name}', controller.buildSite(site.id));
    purchases.add('run=$run visit=$visits unlock ${site.name}');
    await _provision(site);
    return site.id;
  }

  Future<MiningSiteId?> _researchSurveying() async {
    final level = state.technology.surveying;
    await expectAction(
      'research Surveying ${level + 1}',
      controller.purchaseTechnology(TechnologyTrack.surveying),
    );
    purchases.add('run=$run visit=$visits Surveying ${level + 1}');
    milestones.add('SURVEYING ${level + 1}');
    debugPrint(
      'PROGRESS run=$run visit=$visits t=${_t()} Surveying ${level + 1}',
    );
    return null;
  }

  Future<MiningSiteId?> _provision(MiningSiteDefinition site) async {
    final planetId = content.planetForSite(site.id);
    await travel(planetId);
    final bay = await _spawn(RigTier.t1);
    final cell = firstPlayableCell(site);
    await deploy(bay, site.id, cell);
    purchases.add('run=$run visit=$visits provision ${site.name}');
    debugPrint(
      'PROVISION run=$run visit=$visits t=${_t()} site=${site.name} '
      'cell=$cell',
    );
    return site.id;
  }

  Future<MiningSiteId?> _unlockPlanet(MiningPlanetDefinition planet) async {
    await expectAction(
      'survey ${planet.name}',
      controller.surveyPlanet(planet.id),
    );
    onBeforePlanetUnlock?.call(planet);
    await expectAction(
      'unlock ${planet.name}',
      controller.unlockPlanet(planet.id),
    );
    final firstSite = planet.sites.first;
    expect(state.activePlanetId, planet.id);
    expect(state.docks[planet.id], {
      DockBayId.b1: RigTier.t1,
      DockBayId.b2: RigTier.t1,
      DockBayId.b3: null,
      DockBayId.b4: null,
    });
    expect(state.sites[firstSite.id]!.isBuilt, isTrue);
    await expectAction(
      'merge the fresh ${planet.name} rigs',
      controller.mergeDockRigs(DockBayId.b1, DockBayId.b2),
    );
    expect(state.docks[planet.id]![DockBayId.b2], RigTier.t2);
    await deploy(DockBayId.b2, firstSite.id, firstPlayableCell(firstSite));
    purchases.add('run=$run visit=$visits unlock ${planet.name}');
    milestones.add('PLANET ${planet.name}');
    debugPrint(
      'PLANET START run=$run visit=$visits step=${step.inMinutes}m t=${_t()} '
      'planet=${planet.name} starter=${firstSite.name}',
    );
    onPlanetStarted?.call(planet.id);
    return firstSite.id;
  }

  // ---------- Deterministic crew assignment ----------

  int _mineIndex(MiningSiteDefinition site, MiningGridCell cell) => site
      .deposits
      .indexOf(uniqueAdjacentDeposit(deposits: site.deposits, cell: cell)!);

  /// Ordered live slots: highest open band first, then earlier live bands.
  /// Within a band, never-exhausted mines come before refilled ones in
  /// authored order, round-robin one slot per mine before a second.
  List<MiningGridCell> _liveCells(
    MiningSiteDefinition site,
    SiteProgress progress,
    SiteMiningLayout layout,
    int crew,
  ) {
    final cells = <MiningGridCell>[];
    for (
      var bandIndex = layout.openBands - 1;
      bandIndex >= 0 && cells.length < crew;
      bandIndex--
    ) {
      final band = MiningBand.values[bandIndex];
      final indices = [
        for (var index = 0; index < site.deposits.length; index++)
          if (bandForDeposit(site.deposits[index]) == band) index,
      ];
      final live =
          [
            for (final index in indices)
              if (layout.isWorking(index)) index,
          ]..sort((a, b) {
            final exhaustedA = progress.mines[a].everExhausted ? 1 : 0;
            final exhaustedB = progress.mines[b].everExhausted ? 1 : 0;
            if (exhaustedA != exhaustedB) {
              return exhaustedA.compareTo(exhaustedB);
            }
            return a.compareTo(b);
          });
      for (var pass = 0; pass < 4 && cells.length < crew; pass++) {
        var added = false;
        for (final index in live) {
          if (cells.length >= crew) break;
          final deposit = site.deposits[index];
          if (pass >= deposit.capacity) continue;
          final perimeter = site.perimeterCellsByDeposit[deposit]!.toList()
            ..sort(_compareCells);
          if (pass >= perimeter.length) continue;
          cells.add(perimeter[pass]);
          added = true;
        }
        if (!added) break;
      }
    }
    return cells;
  }

  MiningGridCell _parkingCell(
    MiningSiteDefinition site,
    SiteMiningLayout layout,
    Set<MiningGridCell> used,
    Map<int, int> plannedPerMine,
  ) {
    final candidates = <MiningGridCell>[];
    for (var index = 0; index < site.deposits.length; index++) {
      final deposit = site.deposits[index];
      if (deposit.size > layout.openBands) continue;
      if ((plannedPerMine[index] ?? 0) >= deposit.capacity) continue;
      candidates.addAll(site.perimeterCellsByDeposit[deposit]!);
    }
    candidates.sort(_compareCells);
    for (final cell in candidates) {
      if (used.contains(cell)) continue;
      final mine = _mineIndex(site, cell);
      if ((plannedPerMine[mine] ?? 0) >= site.deposits[mine].capacity) {
        continue;
      }
      return cell;
    }
    throw StateError('No legal parking cell on ${site.name}.');
  }

  /// Rank rigs by descending tier then placement order; assign them to the
  /// ordered live slots. A surplus rig keeps its legal dry/previous cell when
  /// free, otherwise takes the first free legal cell.
  List<_PlannedRig> _planSite({
    required MiningSiteDefinition site,
    required SiteProgress progress,
    required List<RigTier> tiers,
  }) {
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final cells = _liveCells(site, progress, layout, tiers.length);
    final ranked = [for (var index = 0; index < tiers.length; index++) index]
      ..sort((a, b) {
        final tier = tiers[b].index.compareTo(tiers[a].index);
        return tier != 0 ? tier : a.compareTo(b);
      });
    final plan = <_PlannedRig>[];
    final used = <MiningGridCell>{};
    final plannedPerMine = <int, int>{};
    for (var slot = 0; slot < cells.length; slot++) {
      final rigIndex = ranked[slot];
      final cell = cells[slot];
      final mine = _mineIndex(site, cell);
      plannedPerMine[mine] = (plannedPerMine[mine] ?? 0) + 1;
      used.add(cell);
      plan.add((
        rigIndex: rigIndex,
        tier: tiers[rigIndex],
        cell: cell,
        working: layout.isWorking(mine),
      ));
    }
    for (var slot = cells.length; slot < ranked.length; slot++) {
      final rigIndex = ranked[slot];
      MiningGridCell? cell = rigIndex < progress.rigPlacements.length
          ? progress.rigPlacements[rigIndex].cell
          : null;
      if (cell != null && used.contains(cell)) cell = null;
      if (cell != null) {
        final mine = _mineIndex(site, cell);
        if ((plannedPerMine[mine] ?? 0) >= site.deposits[mine].capacity) {
          cell = null;
        }
      }
      cell ??= _parkingCell(site, layout, used, plannedPerMine);
      final mine = _mineIndex(site, cell);
      plannedPerMine[mine] = (plannedPerMine[mine] ?? 0) + 1;
      used.add(cell);
      plan.add((
        rigIndex: rigIndex,
        tier: tiers[rigIndex],
        cell: cell,
        working: layout.isWorking(mine),
      ));
    }
    return plan;
  }

  DockBayId? _dockBayWithTier(MiningPlanetId planetId, RigTier tier) {
    for (final bay in DockBayId.values) {
      if (state.docks[planetId]![bay] == tier) return bay;
    }
    return null;
  }

  int _dockOccupancy(MiningPlanetId planetId) =>
      state.docks[planetId]!.values.whereType<RigTier>().length;

  /// The real placement evaluation with the current occupied cells. For an
  /// immediate source→destination pair the source's own cell is excluded, so
  /// both a destination-cell blocker and a target-deposit cap blocker count.
  MiningPlacementResult _evaluateAt(
    MiningSiteDefinition site,
    SiteMiningLayout layout,
    Set<MiningGridCell> occupied,
    MiningGridCell cell, {
    MiningGridCell? excluding,
  }) => evaluateMiningPlacement(
    gridWidth: site.gridWidth,
    gridHeight: site.gridHeight,
    deposits: site.deposits,
    occupiedRigCells: [
      for (final existing in occupied)
        if (existing != excluding) existing,
    ],
    candidate: cell,
    openBands: layout.openBands,
    maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
  );

  /// Realizes the deterministic assignment with public recall/deploy calls.
  /// [extraTier] is a freshly spawned rig already sitting in an empty bay.
  ///
  /// One unblocked source moves straight to its target. When a cycle needs a
  /// freed cell or deposit slot, one real blocker is parked; newly
  /// schedulable moves follow, and a waiting docked rig is deployed as soon
  /// as it is legal. The final cell/tier plan is unchanged. Without a fresh
  /// purchase the dock holds at most one mover plus one blocker (two of the
  /// four bays); a freshly bought rig may add a third waiting rig only until
  /// its slot is legal.
  Future<void> _realize(MiningSiteDefinition site, {RigTier? extraTier}) async {
    final planetId = content.planetForSite(site.id);
    await travel(planetId);
    final progress = state.sites[site.id]!;
    final tiers = [
      for (final placement in progress.rigPlacements) placement.tier,
      if (extraTier != null) extraTier,
    ];
    if (extraTier != null) {
      expect(state.docks[planetId]!.values.whereType<RigTier>().toList(), [
        extraTier,
      ], reason: 'the ${site.name} dock holds only the fresh rig');
    }
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final plan = _planSite(site: site, progress: progress, tiers: tiers);
    final planned = <MiningGridCell, RigTier>{
      for (final entry in plan) entry.cell: entry.tier,
    };
    final claimed = <MiningGridCell>{};
    final kept = <int>{};
    for (var index = 0; index < progress.rigPlacements.length; index++) {
      final placement = progress.rigPlacements[index];
      if (!claimed.contains(placement.cell) &&
          planned[placement.cell] == placement.tier) {
        claimed.add(placement.cell);
        kept.add(index);
      }
    }
    final pending = <int>{
      for (var index = 0; index < progress.rigPlacements.length; index++)
        if (!kept.contains(index)) index,
    };
    final currentCell = <int, MiningGridCell>{
      for (final index in pending) index: progress.rigPlacements[index].cell,
    };
    final occupied = <MiningGridCell>{
      for (final placement in progress.rigPlacements) placement.cell,
    };
    var maxDock = _dockOccupancy(planetId);
    void trackDock() {
      maxDock = math.max(maxDock, _dockOccupancy(planetId));
    }

    List<int> sourcesFor(RigTier tier, int preferred) {
      final sources = <int>[];
      if (pending.contains(preferred) && tiers[preferred] == tier) {
        sources.add(preferred);
      }
      for (final index in (pending.toList()..sort())) {
        if (index == preferred) continue;
        if (tiers[index] == tier) sources.add(index);
      }
      return sources;
    }

    Future<bool> deployWaiting() async {
      for (final bay in DockBayId.values) {
        final tier = state.docks[planetId]![bay];
        if (tier == null) continue;
        for (final entry in plan) {
          if (claimed.contains(entry.cell) || entry.tier != tier) continue;
          if (!_evaluateAt(site, layout, occupied, entry.cell).isAllowed) {
            continue;
          }
          await deploy(bay, site.id, entry.cell);
          claimed.add(entry.cell);
          occupied.add(entry.cell);
          trackDock();
          return true;
        }
      }
      return false;
    }

    Future<bool> movePair() async {
      for (final entry in plan) {
        if (claimed.contains(entry.cell)) continue;
        for (final source in sourcesFor(entry.tier, entry.rigIndex)) {
          final sourceCell = currentCell[source]!;
          if (sourceCell == entry.cell) continue;
          if (!_evaluateAt(
            site,
            layout,
            occupied,
            entry.cell,
            excluding: sourceCell,
          ).isAllowed) {
            continue;
          }
          final result = await controller.recallRig(site.id, sourceCell);
          expect(
            result.isSuccess,
            isTrue,
            reason: 'recall ${site.name} $sourceCell: ${result.message}',
          );
          occupied.remove(sourceCell);
          pending.remove(source);
          currentCell.remove(source);
          trackDock();
          final bay = _dockBayWithTier(planetId, entry.tier);
          expect(
            bay,
            isNotNull,
            reason:
                'the recalled ${entry.tier.name} must be in the '
                '${content.planet(planetId).name} dock',
          );
          await deploy(bay!, site.id, entry.cell);
          claimed.add(entry.cell);
          occupied.add(entry.cell);
          trackDock();
          return true;
        }
      }
      return false;
    }

    Future<bool> parkBlocker() async {
      for (final entry in plan) {
        if (claimed.contains(entry.cell)) continue;
        int? blocker;
        for (final candidate in pending) {
          if (currentCell[candidate] == entry.cell) {
            blocker = candidate;
            break;
          }
        }
        if (blocker == null) {
          final targetMine = _mineIndex(site, entry.cell);
          // A full four-slot site must not mask a full target deposit. Probe
          // the free target with one unrelated occupied rig excluded so the
          // shared evaluator reports the target deposit's own cap; the actual
          // pair and controller calls still use the real state.
          MiningGridCell? unrelated;
          for (final cell in occupied) {
            if (_mineIndex(site, cell) != targetMine) {
              unrelated = cell;
              break;
            }
          }
          final evaluation = _evaluateAt(
            site,
            layout,
            occupied,
            entry.cell,
            excluding: unrelated,
          );
          if (evaluation.isAllowed) continue;
          if (evaluation.rejection != MiningPlacementRejection.mineAtCapacity &&
              evaluation.rejection != MiningPlacementRejection.siteAtCapacity) {
            fail(
              '${site.name} target ${entry.cell} is illegal: '
              '${miningPlacementRejectionMessage(evaluation)}',
            );
          }
          for (final index in (pending.toList()..sort())) {
            if (tiers[index] == entry.tier) continue;
            if (_mineIndex(site, currentCell[index]!) == targetMine) {
              blocker = index;
              break;
            }
          }
        }
        if (blocker == null) continue;
        final blockerCell = currentCell[blocker]!;
        final result = await controller.recallRig(site.id, blockerCell);
        expect(
          result.isSuccess,
          isTrue,
          reason: 'recall blocker ${site.name} $blockerCell: ${result.message}',
        );
        occupied.remove(blockerCell);
        pending.remove(blocker);
        currentCell.remove(blocker);
        trackDock();
        return true;
      }
      return false;
    }

    for (var guard = 0; guard < 64 && claimed.length < plan.length; guard++) {
      if (await deployWaiting()) continue;
      if (await movePair()) continue;
      if (await parkBlocker()) continue;
      fail(
        '${site.name} cannot realize the planned slots: '
        'claimed=$claimed pending=$pending occupied=$occupied '
        'dock=${state.docks[planetId]} '
        'plan=${[for (final entry in plan) '${entry.cell}:${entry.tier.name}']}',
      );
    }
    expect(
      claimed.length,
      plan.length,
      reason: '${site.name} fills every planned slot',
    );
    expect(
      pending,
      isEmpty,
      reason: '${site.name} consumes every unkept mover',
    );
    expect(
      {
        for (final placement in state.sites[site.id]!.rigPlacements)
          placement.cell: placement.tier,
      },
      {for (final entry in plan) entry.cell: entry.tier},
      reason: '${site.name} realizes exactly the planned slots',
    );
    expect(
      state.sites[site.id]!.rigPlacements.length,
      tiers.length,
      reason: '${site.name} keeps the same crew',
    );
    expect(
      state.docks[planetId]!.values.whereType<RigTier>(),
      isEmpty,
      reason: '${site.name} drains the dock',
    );
    expect(
      maxDock,
      lessThanOrEqualTo(extraTier == null ? 2 : 3),
      reason:
          '${site.name} holds at most one mover plus one blocker '
          '(the fresh buy may add one waiting rig)',
    );
  }

  Future<void> _reassignAll() async {
    sweeps++;
    for (final planet in MiningPlanetId.values) {
      if (!state.unlockedPlanetIds.contains(planet)) continue;
      await travel(planet);
      for (final site in content.planet(planet).sites) {
        final progress = state.sites[site.id]!;
        if (!progress.isBuilt || progress.rigPlacements.isEmpty) continue;
        await _realize(site);
      }
    }
    await _restoreFrontier();
  }

  // ---------- Income estimate and discretionary buys ----------

  double _siteIncomeFrom(
    MiningSiteDefinition site,
    List<MiningRigContribution> working,
    List<MiningRigContribution> all,
    TechnologyLevels technology,
  ) {
    if (all.isEmpty) return 0;
    final rate = working.isEmpty
        ? 0.0
        : content.effectiveSiteRate(site.id, working, technology.extraction);
    final capacity = content.effectiveSiteCapacity(
      site.id,
      all,
      technology.logistics,
    );
    final units = math.min(rate * step.inSeconds, capacity);
    return content
        .cargoValue(site.id, MiningAmount.decimal(units), state.relaunchCount)
        .toDouble();
  }

  double _siteIncome(MiningSiteDefinition site, TechnologyLevels technology) {
    final progress = state.sites[site.id]!;
    if (progress.rigPlacements.isEmpty) return 0;
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final working = <MiningRigContribution>[
      for (var index = 0; index < layout.rigContributions.length; index++)
        if (layout.rigMineIndex[index] >= 0 &&
            layout.isWorking(layout.rigMineIndex[index]))
          layout.rigContributions[index],
    ];
    return _siteIncomeFrom(site, working, layout.rigContributions, technology);
  }

  /// The §5 estimate: sum unrounded per-site value over every unlocked staffed
  /// site, including uncommissioned ones. Dry rigs add capacity, not rate.
  double _incomePerVisit([TechnologyLevels? technology]) {
    final levels = technology ?? state.technology;
    var total = 0.0;
    for (final planet in MiningPlanetId.values) {
      if (!state.unlockedPlanetIds.contains(planet)) continue;
      for (final site in content.planet(planet).sites) {
        total += _siteIncome(site, levels);
      }
    }
    return total;
  }

  double _plannedSiteIncome(
    MiningSiteDefinition site,
    List<RigTier> tiers,
    TechnologyLevels technology,
  ) {
    final progress = state.sites[site.id]!;
    final plan = _planSite(site: site, progress: progress, tiers: tiers);
    final working = <MiningRigContribution>[];
    final all = <MiningRigContribution>[];
    for (final entry in plan) {
      final contribution = (
        tier: entry.tier,
        depositSize: uniqueAdjacentDeposit(
          deposits: site.deposits,
          cell: entry.cell,
        )!.size,
      );
      all.add(contribution);
      if (entry.working) working.add(contribution);
    }
    return _siteIncomeFrom(site, working, all, technology);
  }

  double _visitsLeftFor(int? targetCost) {
    if (targetCost == null) return 8;
    final income = _incomePerVisit();
    return income <= 0 ? double.infinity : (targetCost - cash) / income;
  }

  List<_Investment> _investments() {
    final current = _incomePerVisit();
    final technology = TechnologySheetView.from(state: state, content: content);
    final options = <_Investment>[];
    for (final planet in MiningPlanetId.values) {
      if (!state.unlockedPlanetIds.contains(planet)) continue;
      final docks = state.docks[planet]!;
      final hasEmptyBay = docks.values.any((tier) => tier == null);
      for (final site in content.planet(planet).sites) {
        final progress = state.sites[site.id]!;
        if (!progress.isBuilt) continue;
        final rigs = progress.rigPlacements;
        if (rigs.isEmpty) continue;
        final tiers = [for (final rig in rigs) rig.tier];
        final layout = SiteMiningLayout.of(
          content: content,
          site: site,
          progress: progress,
        );
        final siteIncome = _siteIncome(site, state.technology);
        final liveNow = _liveCells(site, progress, layout, tiers.length).length;
        if (rigs.length < MiningContentRegistry.maxDeployedRigsPerSite) {
          final liveNext = _liveCells(
            site,
            progress,
            layout,
            tiers.length + 1,
          ).length;
          if (liveNext > liveNow && hasEmptyBay) {
            final gain =
                _plannedSiteIncome(site, [
                  ...tiers,
                  RigTier.t1,
                ], state.technology) -
                siteIncome;
            options.add((
              label: '${site.name} +T1',
              cost: content.rigCost(planet, RigTier.t1),
              gain: gain,
              buy: () async {
                await travel(planet);
                await _spawn(RigTier.t1);
                await _realize(site, extraTier: RigTier.t1);
              },
            ));
            continue;
          }
        }
        if (rigs.length == MiningContentRegistry.maxDeployedRigsPerSite &&
            hasEmptyBay) {
          int? chosen;
          for (var index = 0; index < rigs.length; index++) {
            if (rigs[index].tier == RigTier.t5) continue;
            if (chosen == null ||
                rigs[index].tier.index < rigs[chosen].tier.index) {
              chosen = index;
            }
          }
          if (chosen != null) {
            final chosenIndex = chosen;
            final chosenTier = tiers[chosenIndex];
            final upgraded = [...tiers];
            upgraded[chosenIndex] = RigTier.values[chosenTier.index + 1];
            final gain =
                _plannedSiteIncome(site, upgraded, state.technology) -
                siteIncome;
            options.add((
              label:
                  '${site.name} ${chosenTier.name}->'
                  '${upgraded[chosenIndex].name}',
              cost: content.rigCost(planet, chosenTier),
              gain: gain,
              buy: () async {
                await travel(planet);
                final bay = await _spawn(chosenTier);
                await expectAction(
                  'upgrade ${site.name} ${chosenTier.name}',
                  controller.upgradePlacedRig(
                    bay,
                    site.id,
                    rigs[chosenIndex].cell,
                  ),
                );
                await _realize(site);
              },
            ));
          }
        }
      }
    }
    for (final track in const [
      TechnologyTrack.extraction,
      TechnologyTrack.logistics,
    ]) {
      final view = technology.track(track);
      if (!view.canPurchase || view.cost == null) continue;
      final next = state.technology.withLevel(
        track,
        state.technology.levelFor(track) + 1,
      );
      options.add((
        label: '${view.name} ${view.level + 1}',
        cost: view.cost!,
        gain: _incomePerVisit(next) - current,
        buy: () => expectAction(
          'research ${view.name}',
          controller.purchaseTechnology(track),
        ),
      ));
    }
    return options;
  }

  Future<void> _buyDiscretionary() async {
    while (true) {
      final target = _progressionTarget();
      if (target != null && cash >= target.cost) return;
      final best = _bestInvestment(
        _investments(),
        cash: cash,
        visitsLeft: _visitsLeftFor(target?.cost),
      );
      if (best == null) return;
      final before = cash;
      await best.buy();
      purchases.add('run=$run visit=$visits ${best.label}');
      debugPrint(
        'BUY run=$run visit=$visits step=${step.inMinutes}m t=${_t()} '
        'label="${best.label}" cost=${best.cost} '
        'gain=${best.gain.toStringAsFixed(2)} cash=$before->$cash',
      );
      expect(cash, lessThan(before), reason: '${best.label} must spend cash');
    }
  }
}

MiningNextGoalView _goal(JourneyPlayer player) => MiningNextGoalView.from(
  state: player.controller.state,
  content: player.content,
  sellableValue: SiteDeckView.from(
    state: player.controller.state,
    content: player.content,
    isBusy: false,
  ).projectedValue,
);

void _expectGoal(
  JourneyPlayer player,
  MiningGoalKind kind,
  String title,
  String point,
) {
  final next = _goal(player);
  expect(next.kind, kind, reason: '$point goal kind');
  expect(next.title, title, reason: '$point goal title');
}

MiningSave _homeworldSeed({
  required DateTime now,
  required int cash,
  required TechnologyLevels technology,
  required Map<MiningSiteId, SiteProgress> sites,
  required Map<DockBayId, RigTier?> docks,
}) {
  final base = MiningSave.initial(nowUtc: now);
  return base.copyWith(
    cash: cash,
    technology: technology,
    sites: {...base.sites, ...sites},
    docks: {...base.docks, MiningPlanetId.homeworld: docks},
  );
}

Map<DockBayId, RigTier?> _emptyDock() => {
  DockBayId.b1: null,
  DockBayId.b2: null,
  DockBayId.b3: null,
  DockBayId.b4: null,
};

DockBayId _filledDockBay(MiningController controller) =>
    DockBayId.values.firstWhere(
      (bay) => controller.state.docks[MiningPlanetId.homeworld]![bay] != null,
    );

MiningGridCell _cellFor(MiningSiteDefinition site, int size, [int nth = 0]) {
  final deposit = site.deposits
      .where((deposit) => deposit.size == size)
      .toList()[nth];
  final cells = site.perimeterCellsByDeposit[deposit]!.toList()
    ..sort(_compareCells);
  return cells.first;
}

MiningGridCell _perimeterCell(
  MiningSiteDefinition site,
  int depositIndex,
  int nth,
) {
  final deposit = site.deposits[depositIndex];
  final cells = site.perimeterCellsByDeposit[deposit]!.toList()
    ..sort(_compareCells);
  return cells[nth];
}

List<MiningGridCell> _motherlodeCells(MiningSiteDefinition site) {
  final deposit = site.deposits.last;
  return site.perimeterCellsByDeposit[deposit]!.toList()..sort(_compareCells);
}

final _journeyLandingSite = MiningContentRegistry.stellarMining().site(
  MiningSiteId.landingBasin,
);

SiteProgress _staffedSite(
  MiningSiteDefinition site, {
  required bool commissioned,
  bool openMotherlode = false,
  int pockets = 1,
}) => SiteProgress(
  stage: MiningSiteStage.built,
  commissioned: commissioned,
  storedAmount: 0,
  rigPlacements: [
    for (var index = 0; index < pockets; index++)
      MiningRigPlacement(tier: RigTier.t1, cell: _cellFor(site, 1, index)),
  ],
  mines: openMotherlode ? openMotherlodeHistory(_journeyLandingSite) : null,
);

Future<MiningController> _controllerOver(
  MiningSave seed, {
  required TestClock clock,
  required MiningContentRegistry content,
  MiningSaveRepository? repository,
}) async {
  SharedPreferences.setMockInitialValues({});
  final repo = repository ?? MiningSaveRepository(content: content);
  await repo.save(seed);
  final controller = MiningController(
    content: content,
    repository: repo,
    nowUtc: clock.call,
  );
  await controller.initialize();
  return controller;
}

/// One full run: the frozen starter merge and deployment, the one-minute
/// active opening through Homeworld mastery and Surveying 3, then cadence
/// visits until final-planet mastery. Returned times are measured from this
/// run's own start.
Future<
  ({
    Duration opening,
    Duration lunar,
    Duration mars,
    Duration ceres,
    Duration io,
  })
>
_playRun(JourneyPlayer player, Duration cadence) async {
  final controller = player.controller;
  final content = player.content;
  final run = player.run;
  final runStart = player.clock.now;

  player.onBeforePlanetUnlock = (planet) => _expectGoal(
    player,
    MiningGoalKind.unlockPlanet,
    'Unlock ${planet.name}',
    '${planet.name} unlock',
  );
  player.onPlanetStarted = (planetId) {
    final planet = content.planet(planetId);
    _expectGoal(
      player,
      MiningGoalKind.commissionSite,
      'Reach the ${planet.sites.first.name} Motherlode',
      '${planet.name} unlock',
    );
  };

  await expectAction(
    'merge the fresh Homeworld rigs',
    controller.mergeDockRigs(DockBayId.b1, DockBayId.b2),
  );
  expect(
    controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b2],
    RigTier.t2,
  );
  const landingId = MiningSiteId.landingBasin;
  final landing = content.site(landingId);
  await player.deploy(DockBayId.b2, landingId, firstPlayableCell(landing));
  expect(
    controller.state.sites[landingId]!.commissioned,
    isFalse,
    reason: 'digging starts production before commissioning',
  );
  player.milestones.add('STARTER Homeworld');
  debugPrint(
    'SEQUENCE run=$run Homeworld merge t1+t1->t2; '
    'deploy Landing Basin',
  );

  // The opening is active play: one-minute returns until Homeworld is
  // mastered and the Lunar requirement is bought, exactly as before.
  player.step = const Duration(minutes: 1);
  bool openingDone() =>
      content.isPlanetMastered(MiningPlanetId.homeworld, player.commissioned) &&
      controller.state.technology.surveying >= 3;

  // The first return proves income before commissioning: the starter pocket
  // drains and sells while the site is still uncommissioned.
  await player.visit();
  expect(player.lastSaleRevenue, greaterThan(0));
  expect(controller.state.sites[landingId]!.commissioned, isFalse);
  expect(controller.state.sites[landingId]!.storedAmount, 0);
  expect(
    controller.state.sites[landingId]!.mines
        .where((mine) => mine.everExhausted)
        .length,
    greaterThanOrEqualTo(1),
  );
  debugPrint(
    'EARLY INCOME run=$run t=${player.clock.now.toIso8601String()} '
    'sale=${player.lastSaleRevenue} commissioned=false',
  );

  await player.playUntil(openingDone, phase: 'opening', maxVisits: 600);
  final opening = player.clock.now.difference(runStart);
  debugPrint(
    'OPENING run=$run step=1m elapsed=${_hours(opening)} '
    'visits=${player.visits} cash=${controller.state.cash} '
    'surveying=${controller.state.technology.surveying}',
  );

  if (!controller.state.unlockedPlanetIds.contains(
    MiningPlanetId.lunarFrontier,
  )) {
    _expectGoal(
      player,
      MiningGoalKind.surveyPlanet,
      'Survey Lunar Frontier',
      'opening complete',
    );
  }

  player.step = cadence;

  // Inactive-planet accrual: Homeworld keeps producing while Lunar is
  // active. Pull the check from the next real cadence visit, not an extra
  // clock jump.
  var inactiveChecked = false;
  player.onRefreshed = () {
    if (inactiveChecked) return;
    if (controller.state.activePlanetId == MiningPlanetId.homeworld) return;
    inactiveChecked = true;
    final before =
        controller.state.sites[landingId]!.storedAmount +
        controller.state.sites[MiningSiteId.carbonRidge]!.storedAmount;
    // The values captured after refresh include the cadence's production.
    expect(
      before,
      greaterThan(0),
      reason: 'unlocked planets keep accruing while inactive',
    );
    debugPrint(
      'INACTIVE accrual run=$run step=${cadence.inHours}h '
      'active=${controller.state.activePlanetId.name} cargo=$before',
    );
  };

  await player.playUntil(
    () => content.isPlanetMastered(
      MiningPlanetId.lunarFrontier,
      player.commissioned,
    ),
    phase: 'Lunar mastery',
    maxVisits: 300,
  );
  player.onRefreshed = null;
  expect(
    inactiveChecked,
    isTrue,
    reason: 'inactive-planet accrual must be checked on a real visit',
  );
  final lunar = player.clock.now.difference(runStart);
  debugPrint(
    'MASTERY run=$run planet=Lunar elapsed=${_hours(lunar)} '
    'visits=${player.visits}',
  );
  if (!controller.state.unlockedPlanetIds.contains(
    MiningPlanetId.marsFrontier,
  )) {
    _expectGoal(
      player,
      MiningGoalKind.surveyPlanet,
      'Survey Mars Frontier',
      'Lunar mastery',
    );
  }

  await player.playUntil(
    () => content.isPlanetMastered(
      MiningPlanetId.marsFrontier,
      player.commissioned,
    ),
    phase: 'Mars mastery',
    maxVisits: 300,
  );
  final mars = player.clock.now.difference(runStart);
  debugPrint(
    'MASTERY run=$run planet=Mars elapsed=${_hours(mars)} '
    'visits=${player.visits}',
  );
  if (!controller.state.unlockedPlanetIds.contains(
    MiningPlanetId.ceresFrontier,
  )) {
    _expectGoal(
      player,
      MiningGoalKind.surveyPlanet,
      'Survey Ceres Frontier',
      'Mars mastery',
    );
  }

  await player.playUntil(
    () => content.isPlanetMastered(
      MiningPlanetId.ceresFrontier,
      player.commissioned,
    ),
    phase: 'Ceres mastery',
    maxVisits: 300,
  );
  final ceres = player.clock.now.difference(runStart);
  debugPrint(
    'MASTERY run=$run planet=Ceres elapsed=${_hours(ceres)} '
    'visits=${player.visits}',
  );
  if (!controller.state.unlockedPlanetIds.contains(MiningPlanetId.ioFrontier)) {
    _expectGoal(
      player,
      MiningGoalKind.surveyPlanet,
      'Survey Io Frontier',
      'Ceres mastery',
    );
  }

  expect(
    StarMapView.from(
      state: controller.state,
      content: content,
    ).isRelaunchUnlocked,
    isFalse,
  );
  final relaunchesBefore = controller.state.relaunchCount;
  final prematureRelaunch = await controller.relaunch();
  expect(prematureRelaunch.isSuccess, isFalse);
  expect(controller.state.relaunchCount, relaunchesBefore);

  await player.playUntil(
    () => content.isPlanetMastered(
      MiningPlanetId.ioFrontier,
      player.commissioned,
    ),
    phase: 'Io mastery',
    maxVisits: 300,
  );
  final io = player.clock.now.difference(runStart);
  debugPrint(
    'MASTERY run=$run planet=Io elapsed=${_hours(io)} '
    'visits=${player.visits}',
  );

  for (final siteId in MiningSiteId.values) {
    expect(controller.state.sites[siteId]!.commissioned, isTrue);
  }
  _expectGoal(player, MiningGoalKind.relaunch, 'Relaunch', 'Io mastery');

  final finalPlanet = content.planet(content.finalPlanetId);
  final finalSite = finalPlanet.sites.last;
  final cashAfterMastery = controller.state.cash;
  final finalPlacements = controller.state.sites[finalSite.id]!.rigPlacements;
  expect(finalPlacements, isNotEmpty);
  final recalledCell = finalPlacements.first.cell;
  final docksBeforeRecall = controller.state.docks[finalPlanet.id]!;
  await expectAction(
    'recall the mastered ${finalSite.name} rig',
    controller.recallRig(finalSite.id, recalledCell),
  );
  final recalledBay = DockBayId.values.firstWhere(
    (bay) =>
        docksBeforeRecall[bay] == null &&
        controller.state.docks[finalPlanet.id]![bay] != null,
  );
  final redeploy = await controller.deployRig(
    recalledBay,
    finalSite.id,
    recalledCell,
  );
  expect(redeploy.isSuccess, isTrue);
  expect(redeploy.message, isNull);
  expect(
    redeploy.masteredPlanetId,
    isNull,
    reason: 'the final planet was already mastered before the redeploy',
  );
  expect(controller.state.cash, cashAfterMastery);

  debugPrint(
    'RUN DONE run=$run step=${cadence.inHours}h opening=${_hours(opening)} '
    'lunar=${_hours(lunar)} mars=${_hours(mars)} ceres=${_hours(ceres)} '
    'io=${_hours(io)} visits=${player.visits} '
    'purchases=${player.purchases.length}',
  );

  return (opening: opening, lunar: lunar, mars: mars, ceres: ceres, io: io);
}

String _hours(Duration duration) =>
    '${(duration.inMinutes / 60).toStringAsFixed(2)}h';

Future<void> _journey(
  Duration cadence, {
  required Duration marsMinimum,
  required Duration marsMaximum,
  required Duration ceresMinimum,
  required Duration ceresMaximum,
  required Duration ioMinimum,
  required Duration ioMaximum,
}) async {
  SharedPreferences.setMockInitialValues({});
  final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
  final content = MiningContentRegistry.stellarMining();
  final repository = MiningSaveRepository(content: content);
  final controller = MiningController(
    content: content,
    repository: repository,
    nowUtc: clock.call,
  );
  final player = JourneyPlayer(controller, clock, content, run: 1);

  await controller.initialize();
  expect(controller.state.cash, 100);
  expect(controller.state.unlockedPlanetIds, {MiningPlanetId.homeworld});
  expect(controller.state.activePlanetId, MiningPlanetId.homeworld);
  expect(controller.state.docks[MiningPlanetId.homeworld], {
    DockBayId.b1: RigTier.t1,
    DockBayId.b2: RigTier.t1,
    DockBayId.b3: null,
    DockBayId.b4: null,
  });
  expect(controller.state.sites[MiningSiteId.landingBasin]!.isBuilt, isTrue);
  _expectGoal(
    player,
    MiningGoalKind.commissionSite,
    'Reach the Landing Basin Motherlode',
    'fresh save',
  );
  expect(
    _goal(player).detail,
    'Exhaust 2 more pockets: deploy a rig on an unexhausted pocket.',
  );

  final run1 = await _playRun(player, cadence);
  expect(run1.lunar, greaterThan(run1.opening));
  expect(run1.mars, greaterThan(run1.lunar));
  expect(run1.ceres, greaterThan(run1.mars));
  expect(run1.io, greaterThan(run1.ceres));

  final beforeReload = controller.state;
  final reloaded = MiningController(
    content: content,
    repository: repository,
    nowUtc: clock.call,
  );
  await reloaded.initialize();
  expect(reloaded.recoveredFromInvalidSave, isFalse);
  expect(reloaded.state.cash, beforeReload.cash);
  expect(reloaded.state.technology, beforeReload.technology);
  expect(reloaded.state.unlockedPlanetIds, MiningPlanetId.values.toSet());
  expect(reloaded.state.activePlanetId, MiningPlanetId.ioFrontier);
  for (final planetId in MiningPlanetId.values) {
    expect(reloaded.state.docks[planetId], beforeReload.docks[planetId]);
  }
  for (final siteId in MiningSiteId.values) {
    expect(reloaded.state.sites[siteId], beforeReload.sites[siteId]);
  }
  debugPrint(
    'RELOAD active=${reloaded.state.activePlanetId.name} '
    'surveying=${reloaded.state.technology.surveying} '
    'ioCash=${reloaded.state.cash} ioSites=3/3',
  );

  // A 30-hour absence accrues exactly the 24-hour safety cap.
  clock.advance(const Duration(hours: 30));
  final returned = MiningController(
    content: content,
    repository: repository,
    nowUtc: clock.call,
  );
  await returned.initialize();
  final away = returned.takePendingReturnSummary();
  expect(away, isNotNull);
  expect(away!.elapsedUsed, const Duration(hours: 24));
  expect(away.wasOfflineCapped, isTrue);
  expect(returned.state.lastAccruedAtUtc, clock.now);

  final relaunch = await returned.relaunch();
  expect(relaunch.isSuccess, isTrue, reason: relaunch.message);

  final run2Player = JourneyPlayer(returned, clock, content, run: 2);
  expect(returned.state.cash, 100);
  expect(returned.state.technology, const TechnologyLevels());
  expect(returned.state.relaunchCount, 1);
  expect(returned.state.activePlanetId, MiningPlanetId.homeworld);
  expect(returned.state.unlockedPlanetIds, {MiningPlanetId.homeworld});
  final run2 = await _playRun(run2Player, cadence);

  double hours(Duration duration) =>
      duration.inMicroseconds / Duration.microsecondsPerHour;
  final ceresPhase = run1.ceres - run1.mars;
  final ioPhase = run1.io - run1.ceres;
  final ratio = hours(ioPhase) / hours(ceresPhase);
  final run2Ratio = hours(run2.io) / hours(run1.io);

  // Report every measurement before asserting any band: an early pacing miss
  // must not hide the other gating evidence.
  final measure =
      'MEASURE step=${cadence.inHours}h '
      'run1 opening=${_hours(run1.opening)} lunar=${_hours(run1.lunar)} '
      'mars=${_hours(run1.mars)} ceres=${_hours(run1.ceres)} '
      'io=${_hours(run1.io)} ioPhase=${_hours(ioPhase)} '
      'ceresPhase=${_hours(ceresPhase)} '
      'ioCeresRatio=${ratio.toStringAsFixed(3)} '
      'run2 opening=${_hours(run2.opening)} lunar=${_hours(run2.lunar)} '
      'mars=${_hours(run2.mars)} ceres=${_hours(run2.ceres)} '
      'io=${_hours(run2.io)} run2Run1Ratio=${run2Ratio.toStringAsFixed(3)} '
      'run1Visits=${player.visits} run2Visits=${run2Player.visits}';
  print(measure);
  print('EVIDENCE step=${cadence.inHours}h run1 targets=${player.targets}');
  print(
    'EVIDENCE step=${cadence.inHours}h run1 '
    'milestones=${player.milestones}',
  );
  print(
    'EVIDENCE step=${cadence.inHours}h run1 '
    'purchases=${player.purchases}',
  );
  print('EVIDENCE step=${cadence.inHours}h run2 targets=${run2Player.targets}');
  print(
    'EVIDENCE step=${cadence.inHours}h run2 '
    'milestones=${run2Player.milestones}',
  );
  print(
    'EVIDENCE step=${cadence.inHours}h run2 '
    'purchases=${run2Player.purchases}',
  );

  final failures = <String>[
    if (run1.opening > const Duration(minutes: 20))
      'opening ${_hours(run1.opening)} > 0.33h (≤20m)',
    if (run1.mars < marsMinimum || run1.mars > marsMaximum)
      'run1 Mars ${_hours(run1.mars)} outside '
          '${_hours(marsMinimum)}-${_hours(marsMaximum)}',
    if (run1.ceres < ceresMinimum || run1.ceres > ceresMaximum)
      'run1 Ceres ${_hours(run1.ceres)} outside '
          '${_hours(ceresMinimum)}-${_hours(ceresMaximum)}',
    if (run1.io < ioMinimum || run1.io > ioMaximum)
      'run1 Io ${_hours(run1.io)} outside '
          '${_hours(ioMinimum)}-${_hours(ioMaximum)}',
    if (ratio < 1.2 || ratio > 2.0)
      'run1 Io/Ceres phase ratio ${ratio.toStringAsFixed(3)} outside 1.2-2.0 '
          '(Io ${_hours(ioPhase)} vs Ceres ${_hours(ceresPhase)})',
    if (cadence == const Duration(hours: 2) && run2.io > run1.io * 0.8)
      'run2/run1 ${run2Ratio.toStringAsFixed(3)} > 0.8 at 2h',
    if (cadence != const Duration(hours: 2) && run2.io >= run1.io)
      'run2/run1 ${run2Ratio.toStringAsFixed(3)} not < 1 at 6h',
  ];
  expect(failures, isEmpty, reason: '$measure\n${failures.join('\n')}');

  final reloadedAfterRelaunch = MiningController(
    content: content,
    repository: repository,
    nowUtc: clock.call,
  );
  await reloadedAfterRelaunch.initialize();
  expect(reloadedAfterRelaunch.state.relaunchCount, 1);
}

void main() {
  test(
    'playUntil reports phase, step, visits, cash and target at its bound',
    () async {
      SharedPreferences.setMockInitialValues({});
      final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
      final content = MiningContentRegistry.stellarMining();
      final controller = MiningController(
        content: content,
        repository: MiningSaveRepository(content: content),
        nowUtc: clock.call,
      );
      await controller.initialize();
      final player = JourneyPlayer(controller, clock, content)
        ..step = const Duration(hours: 2);

      await expectLater(
        player.playUntil(() => false, phase: 'bound probe', maxVisits: 0),
        throwsA(
          predicate<Object>((error) {
            final message = error.toString();
            return message.contains('bound probe') &&
                message.contains('visits of 120 minutes') &&
                message.contains('cash=100') &&
                message.contains('target=');
          }),
        ),
      );
    },
  );

  test('payback selection rejects non-positive gain, over-cash and the strict '
      'cost/gain bound, and keeps first enumeration on a tie', () {
    _Investment option(String label, int cost, double gain) =>
        (label: label, cost: cost, gain: gain, buy: () async {});

    final tie = _bestInvestment(
      [option('first', 100, 50), option('second', 200, 100)],
      cash: 1000,
      visitsLeft: 10,
    );
    expect(tie!.label, 'first');

    expect(
      _bestInvestment(
        [option('boundary', 100, 10)],
        cash: 1000,
        visitsLeft: 10,
      ),
      isNull,
      reason: 'cost/gain equal to visitsLeft is not eligible',
    );
    expect(
      _bestInvestment(
        [option('no gain', 100, 0), option('too dear', 500, 400)],
        cash: 100,
        visitsLeft: 10,
      ),
      isNull,
    );
    expect(
      _bestInvestment(
        [option('low', 100, 20), option('high', 100, 30)],
        cash: 1000,
        visitsLeft: 10,
      )!.label,
      'high',
    );
    expect(
      _bestInvestment([option('free?', 0, 10)], cash: 0, visitsLeft: 10)!.label,
      'free?',
    );
  });

  test(
    'weighted income counts a dry rig capacity but not rate, and prices each '
    'placement by its deposit size',
    () async {
      final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
      final content = MiningContentRegistry.stellarMining();
      final landing = content.site(MiningSiteId.landingBasin);
      final dryDeadline = clock.now.add(const Duration(hours: 1));
      final mines = [
        for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
          const MineProgress(),
      ];
      mines[0] = const MineProgress(everExhausted: true);
      mines[1] = const MineProgress(everExhausted: true);
      mines[3] = MineProgress(
        remainingHp: 0,
        refillAtUtc: dryDeadline,
        everExhausted: true,
      );
      final progress = SiteProgress(
        stage: MiningSiteStage.built,
        commissioned: false,
        storedAmount: 0,
        rigPlacements: [
          MiningRigPlacement(tier: RigTier.t1, cell: _cellFor(landing, 1, 0)),
          MiningRigPlacement(tier: RigTier.t1, cell: _cellFor(landing, 2, 0)),
          MiningRigPlacement(tier: RigTier.t1, cell: _cellFor(landing, 1, 3)),
        ],
        mines: mines,
      );
      final controller = await _controllerOver(
        _homeworldSeed(
          now: clock.now,
          cash: 100,
          technology: const TechnologyLevels(),
          sites: {MiningSiteId.landingBasin: progress},
          docks: _emptyDock(),
        ),
        clock: clock,
        content: content,
      );
      final player = JourneyPlayer(controller, clock, content);
      final metrics = SiteMetrics.of(
        content: content,
        site: landing,
        progress: progress,
        technology: controller.state.technology,
      );
      expect(metrics.rate, closeTo(0.375, 1e-9));
      expect(metrics.capacity, closeTo(3600, 1e-9));
      expect(metrics.idleRigCount, 1);

      // Six-hour visits bind the weighted capacity, so the dry pocket's 900
      // counts even though its rate is zero.
      player.step = const Duration(hours: 6);
      expect(player._incomePerVisit(), closeTo(3600 * 4, 1e-9));

      player.step = const Duration(minutes: 1);
      expect(player._incomePerVisit(), closeTo(0.375 * 60 * 4, 1e-9));
    },
  );

  test(
    'candidates add only a legal live T1 and upgrade only a full site',
    () async {
      final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
      final content = MiningContentRegistry.stellarMining();
      final landing = content.site(MiningSiteId.landingBasin);

      Future<List<String>> labelsFor(List<MiningRigPlacement> rigs) async {
        final controller = await _controllerOver(
          _homeworldSeed(
            now: clock.now,
            cash: 10000000,
            technology: const TechnologyLevels(),
            sites: {
              MiningSiteId.landingBasin: SiteProgress(
                stage: MiningSiteStage.built,
                commissioned: false,
                storedAmount: 0,
                rigPlacements: rigs,
              ),
            },
            docks: _emptyDock(),
          ),
          clock: clock,
          content: content,
        );
        return [
          for (final investment in JourneyPlayer(
            controller,
            clock,
            content,
          )._investments())
            investment.label,
        ];
      }

      final oneRig = [
        MiningRigPlacement(tier: RigTier.t1, cell: _cellFor(landing, 1, 0)),
      ];
      expect(await labelsFor(oneRig), [
        'Landing Basin +T1',
        'Extraction 1',
        'Logistics 1',
      ]);

      final fullT1 = [
        for (var index = 0; index < 4; index++)
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _cellFor(landing, 1, index),
          ),
      ];
      expect(await labelsFor(fullT1), [
        'Landing Basin t1->t2',
        'Extraction 1',
        'Logistics 1',
      ]);

      final fullT5 = [
        for (var index = 0; index < 4; index++)
          MiningRigPlacement(
            tier: RigTier.t5,
            cell: _cellFor(landing, 1, index),
          ),
      ];
      expect(await labelsFor(fullT5), ['Extraction 1', 'Logistics 1']);
    },
  );

  test(
    'mastery-wait horizon is eight visits below, at and above the future '
    'price, then switches to the real next-planet target on mastery',
    () async {
      final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
      final content = MiningContentRegistry.stellarMining();
      final landing = content.site(MiningSiteId.landingBasin);
      final carbon = content.site(MiningSiteId.carbonRidge);
      final granite = content.site(MiningSiteId.graniteCrater);

      for (final cash in [199900, 200000, 200100]) {
        final controller = await _controllerOver(
          _homeworldSeed(
            now: clock.now,
            cash: cash,
            technology: const TechnologyLevels(surveying: 3),
            sites: {
              MiningSiteId.landingBasin: _staffedSite(
                landing,
                commissioned: false,
              ),
              MiningSiteId.carbonRidge: _staffedSite(
                carbon,
                commissioned: false,
              ),
              MiningSiteId.graniteCrater: _staffedSite(
                granite,
                commissioned: false,
              ),
            },
            docks: _emptyDock(),
          ),
          clock: clock,
          content: content,
        );
        final player = JourneyPlayer(controller, clock, content);
        expect(player._progressionTarget(), isNull, reason: 'cash=$cash');
        expect(player._visitsLeftFor(null), 8, reason: 'cash=$cash');
      }

      // A real Motherlode arrival masters Homeworld and switches the target
      // to the authored Lunar price; only then does the actual horizon apply.
      final controller = await _controllerOver(
        _homeworldSeed(
          now: clock.now,
          cash: 150000,
          technology: const TechnologyLevels(surveying: 3),
          sites: {
            MiningSiteId.landingBasin: _staffedSite(
              landing,
              commissioned: true,
              openMotherlode: true,
            ),
            MiningSiteId.carbonRidge: _staffedSite(
              carbon,
              commissioned: true,
              openMotherlode: true,
            ),
            MiningSiteId.graniteCrater: _staffedSite(
              granite,
              commissioned: false,
              openMotherlode: true,
            ),
          },
          docks: _emptyDock(),
        ),
        clock: clock,
        content: content,
      );
      final player = JourneyPlayer(controller, clock, content);
      expect(player._progressionTarget(), isNull);
      expect(player._visitsLeftFor(null), 8);

      await player._reassignAll();
      expect(
        content.isPlanetMastered(MiningPlanetId.homeworld, player.commissioned),
        isTrue,
      );
      expect(
        controller.state.sites[MiningSiteId.graniteCrater]!.commissioned,
        isTrue,
      );
      final target = player._progressionTarget()!;
      expect(target.label, 'Unlock Lunar Frontier');
      expect(target.cost, 200000);
      final expectedHorizon = 50000 / player._incomePerVisit();
      expect(expectedHorizon, greaterThan(8));
      expect(
        player._visitsLeftFor(target.cost),
        closeTo(expectedHorizon, 1e-9),
      );
    },
  );

  test('the assignment uses real recall/deploy, drifts to the authored live '
      'pockets, and is stable on the next visit', () async {
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);
    final repository = _CountingMiningSaveRepository(content: content);
    final controller = await _controllerOver(
      _homeworldSeed(
        now: clock.now,
        cash: 100,
        technology: const TechnologyLevels(),
        sites: {
          MiningSiteId.landingBasin: SiteProgress(
            stage: MiningSiteStage.built,
            commissioned: false,
            storedAmount: 0,
            rigPlacements: [
              MiningRigPlacement(
                tier: RigTier.t1,
                cell: _cellFor(landing, 1, 0),
              ),
              MiningRigPlacement(
                tier: RigTier.t1,
                cell: _cellFor(landing, 1, 2),
              ),
            ],
          ),
        },
        docks: _emptyDock(),
      ),
      clock: clock,
      content: content,
      repository: repository,
    );
    final player = JourneyPlayer(controller, clock, content);
    repository.saves = 0;

    await player._reassignAll();
    expect(repository.saves, greaterThan(0), reason: 'real recall/deploy');
    final placements =
        controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements;
    expect(placements, hasLength(2));
    expect(placements.map((placement) => placement.cell), [
      _cellFor(landing, 1, 0),
      _cellFor(landing, 1, 1),
    ]);
    expect(
      controller.state.docks[MiningPlanetId.homeworld]!.values
          .whereType<RigTier>(),
      isEmpty,
    );
    expect(controller.state.cash, 100);

    repository.saves = 0;
    await player._reassignAll();
    expect(repository.saves, 0, reason: 'already-correct placements stay');
    expect(
      controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
      placements,
    );
  });

  test('a return never resweeps an existing crew without a purchase, so the '
      'single-sweep capacity and income stand', () async {
    SharedPreferences.setMockInitialValues({});
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);
    final deadline = clock.now.add(const Duration(hours: 48));
    // Four equal-tier rigs, three on dry pockets and the last on a dry
    // seam. Every finite mine is dry, so the first sweep moves the whole
    // crew onto the unlimited Motherlode.
    final mines = [
      for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
        if (index < 13)
          MineProgress(
            remainingHp: 0,
            refillAtUtc: deadline,
            everExhausted: true,
          )
        else
          const MineProgress(),
    ];
    final progress = SiteProgress(
      stage: MiningSiteStage.built,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: [
        for (var index = 0; index < 3; index++)
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _cellFor(landing, 1, index),
          ),
        MiningRigPlacement(tier: RigTier.t1, cell: _cellFor(landing, 2, 0)),
      ],
      mines: mines,
    );
    final seed = _homeworldSeed(
      now: clock.now,
      cash: 0,
      technology: const TechnologyLevels(),
      sites: {MiningSiteId.landingBasin: progress},
      docks: _emptyDock(),
    );
    final repository = _CountingMiningSaveRepository(content: content);
    await repository.save(seed);
    final oneSweep = MiningController(
      content: content,
      repository: repository,
      nowUtc: clock.call,
    );
    await oneSweep.initialize();
    final oneSweepPlayer = JourneyPlayer(oneSweep, clock, content)
      ..step = const Duration(hours: 6);
    repository.saves = 0;
    await oneSweepPlayer._reassignAll();
    final sweepSaves = repository.saves;
    final expectedPlacements =
        oneSweep.state.sites[MiningSiteId.landingBasin]!.rigPlacements;
    final expectedMetrics = SiteMetrics.of(
      content: content,
      site: landing,
      progress: oneSweep.state.sites[MiningSiteId.landingBasin]!,
      technology: oneSweep.state.technology,
    );
    final expectedIncome = oneSweepPlayer._incomePerVisit();
    expect(expectedPlacements, hasLength(4));
    expect(expectedMetrics.idleRigCount, 0);
    expect(sweepSaves, greaterThan(0));

    // Re-seed and run the real return path. Cash is zero, no rig produces
    // during the dry six-hour step, so the second progression pass is a
    // no-op; the state must stay exactly at the one-sweep result.
    await repository.save(seed);
    final returner = MiningController(
      content: content,
      repository: repository,
      nowUtc: clock.call,
    );
    await returner.initialize();
    final returnerPlayer = JourneyPlayer(returner, clock, content)
      ..step = const Duration(hours: 6);
    repository.saves = 0;
    await returnerPlayer.visit();
    // A second sweep over an already-optimal crew mutates nothing, so the
    // save count below cannot catch one on its own; the counter can.
    expect(returnerPlayer.sweeps, 1, reason: 'a return runs exactly one sweep');
    expect(
      repository.saves,
      sweepSaves,
      reason: 'a return must not run a second sweep without a purchase',
    );
    expect(
      returner.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
      expectedPlacements,
    );
    final returnMetrics = SiteMetrics.of(
      content: content,
      site: landing,
      progress: returner.state.sites[MiningSiteId.landingBasin]!,
      technology: returner.state.technology,
    );
    expect(returnMetrics.capacity, expectedMetrics.capacity);
    expect(returnMetrics.rate, expectedMetrics.rate);
    expect(returnerPlayer._incomePerVisit(), expectedIncome);
  });

  test('multi-mover reassignment recalls one rig and redeploys it through the '
      'first empty bay before the next', () async {
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);
    final deadline = clock.now.add(const Duration(hours: 48));
    // Two exhausted pockets open the seams; three rigs on pockets all move
    // to the three live seams, so every destination is free.
    final mines = [
      for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
        if (index <= 1 || index == 3)
          MineProgress(
            remainingHp: 0,
            refillAtUtc: deadline,
            everExhausted: true,
          )
        else
          const MineProgress(),
    ];
    final progress = SiteProgress(
      stage: MiningSiteStage.built,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: [
        for (var index = 0; index < 3; index++)
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _cellFor(landing, 1, index),
          ),
      ],
      mines: mines,
    );
    final repository = _DockRecordingRepository(content: content);
    final controller = await _controllerOver(
      _homeworldSeed(
        now: clock.now,
        cash: 0,
        technology: const TechnologyLevels(),
        sites: {MiningSiteId.landingBasin: progress},
        docks: _emptyDock(),
      ),
      clock: clock,
      content: content,
      repository: repository,
    );
    final player = JourneyPlayer(controller, clock, content);
    repository.dockSnapshots.clear();

    await player._realize(landing);

    expect(repository.dockSnapshots, [
      [RigTier.t1],
      [],
      [RigTier.t1],
      [],
      [RigTier.t1],
      [],
    ], reason: 'each recall lands in the first empty bay and drains at once');
    expect(
      repository.dockSnapshots.fold<int>(
        0,
        (most, dock) => math.max(most, dock.length),
      ),
      1,
      reason: 'a bulk recall would hold all three movers together',
    );
    final placements =
        controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements;
    expect(placements.map((placement) => placement.cell), [
      _cellFor(landing, 2, 0),
      _cellFor(landing, 2, 1),
      _cellFor(landing, 2, 2),
    ]);
    expect(
      controller.state.docks[MiningPlanetId.homeworld]!.values
          .whereType<RigTier>(),
      isEmpty,
    );
  });

  test('deploy derives the mastery transition and asserts the exact result for '
      'a non-reward planet and a repeat deploy', () async {
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);
    final carbon = content.site(MiningSiteId.carbonRidge);
    final granite = content.site(MiningSiteId.graniteCrater);
    const graniteId = MiningSiteId.graniteCrater;
    final graniteMotherlode = _cellFor(granite, 4);
    final controller = await _controllerOver(
      _homeworldSeed(
        now: clock.now,
        cash: 100,
        technology: const TechnologyLevels(),
        sites: {
          MiningSiteId.landingBasin: _staffedSite(
            landing,
            commissioned: true,
            openMotherlode: true,
          ),
          MiningSiteId.carbonRidge: _staffedSite(
            carbon,
            commissioned: true,
            openMotherlode: true,
          ),
          graniteId: _staffedSite(
            granite,
            commissioned: false,
            openMotherlode: true,
          ),
        },
        docks: {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: null,
          DockBayId.b3: null,
          DockBayId.b4: null,
        },
      ),
      clock: clock,
      content: content,
    );
    final player = JourneyPlayer(controller, clock, content);

    final mastering = await player.deploy(
      DockBayId.b1,
      graniteId,
      graniteMotherlode,
    );
    expect(mastering.masteredPlanetId, MiningPlanetId.homeworld);
    expect(mastering.message, isNull, reason: 'Homeworld pays no reward');
    expect(controller.state.cash, 100);
    expect(
      content.isPlanetMastered(MiningPlanetId.homeworld, player.commissioned),
      isTrue,
    );

    expect(
      (await controller.recallRig(graniteId, graniteMotherlode)).isSuccess,
      isTrue,
    );
    final repeat = await player.deploy(
      _filledDockBay(controller),
      graniteId,
      graniteMotherlode,
    );
    expect(repeat.masteredPlanetId, isNull);
    expect(repeat.message, isNull);
    expect(controller.state.cash, 100);
    expect(
      controller.state.sites[graniteId]!.commissioned,
      isTrue,
      reason: 'a repeat Motherlode deploy keeps commissioning',
    );
  });

  test('reassignment frees a deposit-cap blocker before moving onto the first '
      'two pockets', () async {
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);
    // A legal T2 sits on the second pocket's canonical cell while a legal
    // T1 sits on a noncanonical cell of the first pocket. The plan wants
    // T2 on the first pocket's canonical cell, but the first pocket's cap
    // is one and the T1 blocks it.
    final firstPocketCanonical = _perimeterCell(landing, 0, 0);
    final firstPocketOther = _perimeterCell(landing, 0, 1);
    final secondPocketCanonical = _perimeterCell(landing, 1, 0);
    final progress = SiteProgress(
      stage: MiningSiteStage.built,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: [
        MiningRigPlacement(tier: RigTier.t2, cell: secondPocketCanonical),
        MiningRigPlacement(tier: RigTier.t1, cell: firstPocketOther),
      ],
    );
    final repository = _DockRecordingRepository(content: content);
    final controller = await _controllerOver(
      _homeworldSeed(
        now: clock.now,
        cash: 0,
        technology: const TechnologyLevels(),
        sites: {MiningSiteId.landingBasin: progress},
        docks: _emptyDock(),
      ),
      clock: clock,
      content: content,
      repository: repository,
    );
    final player = JourneyPlayer(controller, clock, content);
    repository.dockBaySnapshots.clear();

    await player._realize(landing);

    expect(
      {
        for (final placement
            in controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements)
          placement.cell: placement.tier,
      },
      {firstPocketCanonical: RigTier.t2, secondPocketCanonical: RigTier.t1},
    );
    expect(repository.dockBaySnapshots, [
      {DockBayId.b1: RigTier.t1},
      {DockBayId.b1: RigTier.t1, DockBayId.b2: RigTier.t2},
      {DockBayId.b1: RigTier.t1},
      <DockBayId, RigTier>{},
    ]);
    expect(
      repository.dockBaySnapshots.fold<int>(
        0,
        (most, dock) => math.max(most, dock.length),
      ),
      2,
      reason: 'one parked blocker plus one mover, never a bulk recall',
    );
  });

  test('reassignment probes the target deposit past a full site for a four-rig '
      'cap blocker', () async {
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);
    final pocketCanonical = [
      for (var index = 0; index < 4; index++) _perimeterCell(landing, index, 0),
    ];
    // T3 sits on a noncanonical perimeter of pocket 1; T4 on pocket 2's
    // canonical cell; T2 and T1 are already correct on pockets 3 and 4.
    // All four site slots are occupied, so the target cell is free but its
    // cap-one deposit is full.
    final progress = SiteProgress(
      stage: MiningSiteStage.built,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: [
        MiningRigPlacement(
          tier: RigTier.t3,
          cell: _perimeterCell(landing, 0, 1),
        ),
        MiningRigPlacement(tier: RigTier.t4, cell: pocketCanonical[1]),
        MiningRigPlacement(tier: RigTier.t2, cell: pocketCanonical[2]),
        MiningRigPlacement(tier: RigTier.t1, cell: pocketCanonical[3]),
      ],
    );
    final repository = _DockRecordingRepository(content: content);
    final controller = await _controllerOver(
      _homeworldSeed(
        now: clock.now,
        cash: 0,
        technology: const TechnologyLevels(),
        sites: {MiningSiteId.landingBasin: progress},
        docks: _emptyDock(),
      ),
      clock: clock,
      content: content,
      repository: repository,
    );
    final player = JourneyPlayer(controller, clock, content);
    repository.dockBaySnapshots.clear();

    await player._realize(landing);

    expect(
      {
        for (final placement
            in controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements)
          placement.cell: placement.tier,
      },
      {
        pocketCanonical[0]: RigTier.t4,
        pocketCanonical[1]: RigTier.t3,
        pocketCanonical[2]: RigTier.t2,
        pocketCanonical[3]: RigTier.t1,
      },
    );
    expect(repository.dockBaySnapshots, [
      {DockBayId.b1: RigTier.t3},
      {DockBayId.b1: RigTier.t3, DockBayId.b2: RigTier.t4},
      {DockBayId.b1: RigTier.t3},
      <DockBayId, RigTier>{},
    ]);
    expect(
      repository.dockBaySnapshots.fold<int>(
        0,
        (most, dock) => math.max(most, dock.length),
      ),
      2,
      reason: 'one parked blocker plus one mover, never a bulk recall',
    );
  });

  test(
    'reassignment resolves a legal four-tier Motherlode cycle with one mover '
    'and one blocker',
    () async {
      final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
      final content = MiningContentRegistry.stellarMining();
      final landing = content.site(MiningSiteId.landingBasin);
      final cells = _motherlodeCells(landing);
      expect(cells.length, greaterThanOrEqualTo(4));
      final reversed = [RigTier.t1, RigTier.t2, RigTier.t3, RigTier.t4];
      final progress = SiteProgress(
        stage: MiningSiteStage.built,
        commissioned: true,
        storedAmount: 0,
        rigPlacements: [
          for (var index = 0; index < 4; index++)
            MiningRigPlacement(tier: reversed[index], cell: cells[index]),
        ],
        mines: openMotherlodeHistory(_journeyLandingSite),
      );
      final repository = _DockRecordingRepository(content: content);
      final controller = await _controllerOver(
        _homeworldSeed(
          now: clock.now,
          cash: 0,
          technology: const TechnologyLevels(),
          sites: {MiningSiteId.landingBasin: progress},
          docks: _emptyDock(),
        ),
        clock: clock,
        content: content,
        repository: repository,
      );
      final player = JourneyPlayer(controller, clock, content);
      repository.dockBaySnapshots.clear();

      await player._realize(landing);

      expect(
        {
          for (final placement
              in controller
                  .state
                  .sites[MiningSiteId.landingBasin]!
                  .rigPlacements)
            placement.cell: placement.tier,
        },
        {
          cells[0]: RigTier.t4,
          cells[1]: RigTier.t3,
          cells[2]: RigTier.t2,
          cells[3]: RigTier.t1,
        },
      );
      expect(repository.dockBaySnapshots, [
        {DockBayId.b1: RigTier.t1},
        {DockBayId.b1: RigTier.t1, DockBayId.b2: RigTier.t4},
        {DockBayId.b1: RigTier.t1},
        <DockBayId, RigTier>{},
        {DockBayId.b1: RigTier.t2},
        {DockBayId.b1: RigTier.t2, DockBayId.b2: RigTier.t3},
        {DockBayId.b1: RigTier.t2},
        <DockBayId, RigTier>{},
      ]);
      expect(
        repository.dockBaySnapshots.fold<int>(
          0,
          (most, dock) => math.max(most, dock.length),
        ),
        2,
        reason: 'at most one mover plus one blocker',
      );
    },
  );

  test(
    'the same progress target logs ready at the actual purchase boundary',
    () async {
      final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
      final content = MiningContentRegistry.stellarMining();
      final landing = content.site(MiningSiteId.landingBasin);
      // One dry pocket T1 produces 45 cash over the 2h visit, crossing the
      // 200,000 Lunar unlock from 199,980 without flooding the buy log.
      SiteProgress emptyCommissioned() => SiteProgress(
        stage: MiningSiteStage.built,
        commissioned: true,
        storedAmount: 0,
        rigPlacements: const [],
        mines: openMotherlodeHistory(_journeyLandingSite),
      );
      final controller = await _controllerOver(
        _homeworldSeed(
          now: clock.now,
          cash: 199980,
          technology: const TechnologyLevels(surveying: 3),
          sites: {
            MiningSiteId.landingBasin: _staffedSite(
              landing,
              commissioned: true,
              openMotherlode: true,
            ),
            MiningSiteId.carbonRidge: emptyCommissioned(),
            MiningSiteId.graniteCrater: emptyCommissioned(),
          },
          docks: _emptyDock(),
        ),
        clock: clock,
        content: content,
      );
      final player = JourneyPlayer(controller, clock, content)
        ..step = const Duration(hours: 2);

      player._noteTarget();
      player._noteTarget();
      final before = player.targets
          .where((line) => line.contains('label="Unlock Lunar Frontier"'))
          .toList();
      expect(before, hasLength(1), reason: 'unaffordable visits stay deduped');
      expect(before.single, isNot(contains(' ready ')));

      await player.visit();

      final after = player.targets
          .where((line) => line.contains('label="Unlock Lunar Frontier"'))
          .toList();
      expect(after, hasLength(2));
      expect(after.first, isNot(contains(' ready ')));
      expect(after.last, contains(' ready '));
      expect(after.last, contains('cashTarget=200000'));
    },
  );

  test('public starter rigs dry, idle, open a second distinct gate, refill and '
      'keep the depth open across a reload', () async {
    SharedPreferences.setMockInitialValues({});
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final repository = MiningSaveRepository(content: content);
    final controller = MiningController(
      content: content,
      repository: repository,
      nowUtc: clock.call,
    );
    await controller.initialize();
    const landingId = MiningSiteId.landingBasin;
    final landing = content.site(landingId);
    final pocketCells = [
      for (final deposit
          in landing.deposits.where((deposit) => deposit.size == 1).take(2))
        (_cellFor(landing, 1, landing.deposits.indexOf(deposit))),
    ];

    for (final (bay, cell) in [
      (DockBayId.b1, pocketCells[0]),
      (DockBayId.b2, pocketCells[1]),
    ]) {
      final result = await controller.deployRig(bay, landingId, cell);
      expect(result.isSuccess, isTrue, reason: result.message);
    }
    expect(controller.state.sites[landingId]!.commissioned, isFalse);

    clock.now = clock.now.add(const Duration(seconds: 90));
    controller.refresh();
    var progress = controller.state.sites[landingId]!;
    expect(progress.mines[0].remainingHp, 0);
    expect(progress.mines[1].remainingHp, 0);
    expect(progress.mines[0].everExhausted, isTrue);
    expect(progress.mines[1].everExhausted, isTrue);
    expect(progress.storedAmount, closeTo(15, 1e-9));
    expect(
      SiteMiningLayout.of(
        content: content,
        site: landing,
        progress: progress,
      ).openBands,
      2,
    );

    clock.now = clock.now.add(const Duration(minutes: 1));
    controller.refresh();
    progress = controller.state.sites[landingId]!;
    expect(progress.storedAmount, closeTo(15, 1e-9), reason: 'dry idles');
    expect(progress.mines[0].remainingHp, 0);

    expect((await controller.sellAllCargo()).isSuccess, isTrue);
    expect(
      (await controller.recallRig(landingId, pocketCells[0])).isSuccess,
      isTrue,
    );
    final firstSeam = _cellFor(landing, 2, 0);
    expect(
      (await controller.deployRig(
        _filledDockBay(controller),
        landingId,
        firstSeam,
      )).isSuccess,
      isTrue,
    );
    expect(
      controller.state.sites[landingId]!.mines[0].remainingHp,
      0,
      reason: 'refill is two real hours away',
    );

    clock.now = clock.now.add(const Duration(seconds: 360));
    controller.refresh();
    progress = controller.state.sites[landingId]!;
    expect(progress.mines[6].remainingHp, 0);
    expect(
      SiteMiningLayout.of(
        content: content,
        site: landing,
        progress: progress,
      ).openBands,
      2,
      reason: 'one distinct seam is not two',
    );

    expect((await controller.sellAllCargo()).isSuccess, isTrue);
    expect(
      (await controller.recallRig(landingId, pocketCells[1])).isSuccess,
      isTrue,
    );
    final secondSeam = _cellFor(landing, 2, 1);
    expect(
      (await controller.deployRig(
        _filledDockBay(controller),
        landingId,
        secondSeam,
      )).isSuccess,
      isTrue,
    );
    clock.now = clock.now.add(const Duration(seconds: 360));
    controller.refresh();
    progress = controller.state.sites[landingId]!;
    expect(progress.mines[7].remainingHp, 0);
    final openAfterGate = SiteMiningLayout.of(
      content: content,
      site: landing,
      progress: progress,
    ).openBands;
    expect(openAfterGate, 3);

    final pocketRefill = progress.mines[0].refillAtUtc!;
    clock.now = pocketRefill;
    controller.refresh();
    progress = controller.state.sites[landingId]!;
    expect(progress.mines[0].remainingHp, isNull);
    expect(progress.mines[0].refillAtUtc, isNull);
    expect(progress.mines[0].everExhausted, isTrue);
    expect(progress.mines[1].remainingHp, isNull);
    expect(
      SiteMiningLayout.of(
        content: content,
        site: landing,
        progress: progress,
      ).openBands,
      openAfterGate,
      reason: 'refill never relocks',
    );

    final reloaded = MiningController(
      content: content,
      repository: repository,
      nowUtc: clock.call,
    );
    await reloaded.initialize();
    final reloadedProgress = reloaded.state.sites[landingId]!;
    expect(reloadedProgress.mines[0].remainingHp, isNull);
    expect(reloadedProgress.mines[0].everExhausted, isTrue);
    expect(
      SiteMiningLayout.of(
        content: content,
        site: landing,
        progress: reloadedProgress,
      ).openBands,
      openAfterGate,
    );

    final cargoBefore = reloadedProgress.storedAmount;
    clock.now = reloadedProgress.mines[7].refillAtUtc!;
    clock.now = clock.now.add(const Duration(seconds: 1));
    reloaded.refresh();
    expect(
      reloaded.state.sites[landingId]!.storedAmount,
      greaterThan(cargoBefore),
      reason: 'the refilled seam works again',
    );
    expect(
      reloaded.state.sites[landingId]!.commissioned,
      isFalse,
      reason: 'production still runs before commissioning',
    );
  });

  test('selling then recalling on a live clock is rejected for a lone working '
      'rig and succeeds once its mine is dry', () async {
    SharedPreferences.setMockInitialValues({});
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final repository = MiningSaveRepository(content: content);
    final controller = MiningController(
      content: content,
      repository: repository,
      nowUtc: clock.call,
    );
    await controller.initialize();
    const landingId = MiningSiteId.landingBasin;
    final landing = content.site(landingId);
    final pocket = _cellFor(landing, 1, 0);

    expect(
      (await controller.deployRig(DockBayId.b1, landingId, pocket)).isSuccess,
      isTrue,
    );
    // The only rig owns the whole 900 pocket capacity.
    clock.now = clock.now.add(const Duration(seconds: 30));
    controller.refresh();
    expect(
      controller.state.sites[landingId]!.storedAmount,
      closeTo(3.75, 1e-9),
    );
    expect((await controller.sellAllCargo()).isSuccess, isTrue);
    expect(controller.state.sites[landingId]!.storedAmount, 0);

    // The sale is the accrual anchor: one more tick adds 0.125 cargo while
    // the post-recall capacity is zero, so the recall is rejected.
    clock.now = clock.now.add(const Duration(seconds: 1));
    final blocked = await controller.recallRig(landingId, pocket);
    expect(blocked.isSuccess, isFalse);
    expect(blocked.message, 'Sell cargo before recalling this rig.');
    expect(
      controller.state.sites[landingId]!.rigPlacements,
      hasLength(1),
      reason: 'a rejected recall must not recall the rig',
    );
    expect(controller.state.sites[landingId]!.storedAmount, 0);

    // The pocket ran dry at 60s and stays dry well past this anchor. A
    // dry mine adds no cargo, so the same sell-then-recall sequence fits
    // the zero capacity.
    clock.now = clock.now.add(const Duration(seconds: 59));
    controller.refresh();
    expect(controller.state.sites[landingId]!.mines[0].remainingHp, 0);
    expect((await controller.sellAllCargo()).isSuccess, isTrue);
    clock.now = clock.now.add(const Duration(seconds: 1));
    expect((await controller.recallRig(landingId, pocket)).isSuccess, isTrue);
    expect(controller.state.sites[landingId]!.rigPlacements, isEmpty);
    expect(
      controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
      RigTier.t1,
    );
  });

  test('a second working rig keeps capacity so sell then recall succeeds after '
      'a positive clock step', () async {
    SharedPreferences.setMockInitialValues({});
    final clock = TestClock(DateTime.utc(2026, 8, 27, 12));
    final content = MiningContentRegistry.stellarMining();
    final repository = MiningSaveRepository(content: content);
    final controller = MiningController(
      content: content,
      repository: repository,
      nowUtc: clock.call,
    );
    await controller.initialize();
    const landingId = MiningSiteId.landingBasin;
    final landing = content.site(landingId);
    final pockets = [_cellFor(landing, 1, 0), _cellFor(landing, 1, 1)];
    expect(
      (await controller.deployRig(
        DockBayId.b1,
        landingId,
        pockets[0],
      )).isSuccess,
      isTrue,
    );
    expect(
      (await controller.deployRig(
        DockBayId.b2,
        landingId,
        pockets[1],
      )).isSuccess,
      isTrue,
    );
    clock.now = clock.now.add(const Duration(seconds: 30));
    controller.refresh();
    expect(controller.state.sites[landingId]!.storedAmount, closeTo(7.5, 1e-9));
    expect((await controller.sellAllCargo()).isSuccess, isTrue);
    expect(controller.state.sites[landingId]!.storedAmount, 0);

    // The remaining live rig keeps 900 capacity, which covers the 0.25
    // produced by both rigs in the tick before the recall is processed.
    clock.now = clock.now.add(const Duration(seconds: 1));
    expect(
      (await controller.recallRig(landingId, pockets[0])).isSuccess,
      isTrue,
    );
    expect(
      controller.state.sites[landingId]!.storedAmount,
      closeTo(0.25, 1e-9),
    );
    expect(
      controller.state.sites[landingId]!.rigPlacements.single.cell,
      pockets[1],
    );
    expect(
      controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
      RigTier.t1,
    );
  });

  for (final (
        cadence,
        marsMinimum,
        marsMaximum,
        ceresMinimum,
        ceresMaximum,
        ioMinimum,
        ioMaximum,
      )
      in const [
        // A return every storage window: about a day of returns to Mars,
        // about two to Ceres, about three and a half to Io.
        (
          Duration(hours: 2),
          Duration(hours: 24),
          Duration(hours: 60),
          Duration(hours: 40),
          Duration(hours: 90),
          Duration(days: 3),
          Duration(days: 6),
        ),
        // Four visits a day: storage caps between visits.
        (
          Duration(hours: 6),
          Duration(days: 2),
          Duration(days: 4),
          Duration(days: 4),
          Duration(days: 8),
          Duration(days: 7),
          Duration(days: 14),
        ),
      ]) {
    test(
      'fresh public actions master Mars at ${cadence.inHours}h visits within '
      '${marsMinimum.inHours}-${marsMaximum.inHours}h, Ceres within '
      '${ceresMinimum.inHours}-${ceresMaximum.inHours}h, Io within '
      '${ioMinimum.inHours}-${ioMaximum.inHours}h, and relaunch a faster '
      'second run',
      () => _journey(
        cadence,
        marsMinimum: marsMinimum,
        marsMaximum: marsMaximum,
        ceresMinimum: ceresMinimum,
        ceresMaximum: ceresMaximum,
        ioMinimum: ioMinimum,
        ioMaximum: ioMaximum,
      ),
    );
  }
}
