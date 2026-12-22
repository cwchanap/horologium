import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_simulation.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/site_mining_layout.dart';

final _maxCash = BigInt.from(
  kIsWeb ? 0x1fffffffffffff : int.parse('9223372036854775807'),
);

class MiningActionResult {
  const MiningActionResult.success({
    this.message,
    this.dockBayId,
    this.masteredPlanetId,
  }) : isSuccess = true;

  const MiningActionResult.failure(this.message)
    : isSuccess = false,
      dockBayId = null,
      masteredPlanetId = null;

  final bool isSuccess;
  final String? message;

  /// The dock bay a successful [spawnRig] filled; null for every other
  /// action and for failures.
  final DockBayId? dockBayId;

  /// The planet a successful [deployRig] or [moveRig] just mastered; null for
  /// every other action, for failures, and for an arrival on an already
  /// mastered planet.
  final MiningPlanetId? masteredPlanetId;
}

class MiningSaleResult {
  const MiningSaleResult.success({
    required this.revenue,
    required this.sold,
    required this.kept,
  }) : isSuccess = true,
       message = null;
  const MiningSaleResult.failure(this.message)
    : isSuccess = false,
      revenue = null,
      sold = null,
      kept = null;

  final bool isSuccess;
  final int? revenue;
  final Map<ResourceType, double>? sold;

  /// Units this tap moved from cargo into the stock, only where above 0.
  final Map<ResourceType, int>? kept;
  final String? message;
}

class MiningController {
  MiningController({
    required this.content,
    required this.repository,
    required DateTime Function() nowUtc,
  }) : _nowUtc = nowUtc,
       simulation = MiningSimulation(content);

  final MiningContentRegistry content;
  final MiningSaveRepository repository;
  final MiningSimulation simulation;
  final DateTime Function() _nowUtc;

  late MiningSave _state;
  MiningSave get state => _state;

  Future<void> _mutationChain = Future<void>.value();
  int _pendingMutations = 0;
  bool get isBusy => _pendingMutations > 0;

  bool recoveredFromInvalidSave = false;
  OfflineProductionSummary? _pendingReturnSummary;

  Future<void> initialize() async {
    // One clock sample anchors both a fresh state and its accrual, so a
    // missing or recovered save never reports an away interval.
    final now = _nowUtc().toUtc();
    final loaded = await repository.load(nowUtc: now);
    recoveredFromInvalidSave = loaded.recoveredFromInvalidSave;
    final accrued = simulation.accrue(loaded.state, now);
    _state = accrued.state;
    // Forward any positive away interval, even one that produced nothing: the
    // shell decides whether it is long enough or needs the player.
    if (accrued.summary.elapsedAway > Duration.zero) {
      _pendingReturnSummary = accrued.summary;
    }
    // Persist the freshly constructed initial or recovered state so a quick
    // enter-and-back does not race the menu's save-presence check against the
    // unawaited dispose checkpoint. Existing valid saves are not rewritten
    // here; they persist through gameplay mutations and lifecycle checkpoints.
    // This convenience write is best-effort: the in-memory state is already
    // constructed and playable, so a transient storage failure must not brick
    // the screen. The next mutation or lifecycle checkpoint retries the save.
    if (loaded.wasMissing || loaded.recoveredFromInvalidSave) {
      try {
        await repository.save(_state);
      } catch (e, stackTrace) {
        if (kDebugMode) {
          debugPrint('Initial mining save persistence failed: $e\n$stackTrace');
        }
      }
    }
  }

  AccrualResult refresh() {
    if (isBusy) {
      return simulation.accrue(_state, _state.lastAccruedAtUtc);
    }
    final accrued = simulation.accrue(_state, _nowUtc().toUtc());
    _state = accrued.state;
    return accrued;
  }

  OfflineProductionSummary? takePendingReturnSummary() {
    final summary = _pendingReturnSummary;
    _pendingReturnSummary = null;
    return summary;
  }

  Future<T> _enqueueMutation<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _pendingMutations++;
    _mutationChain = _mutationChain.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _pendingMutations--;
      }
    });
    return completer.future;
  }

  MiningActionResult? _activePlanetSiteFailure(
    MiningSiteId id,
    MiningSave state,
  ) {
    if (content.planetForSite(id) != state.activePlanetId) {
      return const MiningActionResult.failure(
        'Site is not on the active planet.',
      );
    }
    return null;
  }

  Set<MiningSiteId> _commissionedSiteIds(MiningSave state) => state
      .sites
      .entries
      .where((entry) => entry.value.commissioned)
      .map((entry) => entry.key)
      .toSet();

  Future<MiningActionResult> surveySite(MiningSiteId id) => _advanceSite(
    id,
    targetStage: MiningSiteStage.surveyed,
    advance: (state, definition, progress) {
      if (progress.stage != MiningSiteStage.prospect) {
        return const MiningActionResult.failure('Site already surveyed.');
      }
      final requiredSite = definition.requiredSite;
      if (requiredSite != null && !state.sites[requiredSite]!.isBuilt) {
        return const MiningActionResult.failure(
          'Build the previous site first.',
        );
      }
      if (state.technology.surveying < definition.requiredSurveyingLevel) {
        return MiningActionResult.failure(
          'Requires Surveying ${definition.requiredSurveyingLevel}.',
        );
      }
      return null;
    },
    cost: (definition) => definition.surveyCost,
  );

  Future<MiningActionResult> buildSite(MiningSiteId id) => _advanceSite(
    id,
    targetStage: MiningSiteStage.built,
    advance: (_, _, progress) {
      if (progress.stage == MiningSiteStage.prospect) {
        return const MiningActionResult.failure('Survey the site first.');
      }
      if (progress.stage == MiningSiteStage.built) {
        return const MiningActionResult.failure('Site already built.');
      }
      return null;
    },
    cost: (definition) => definition.buildCost,
  );

  Future<MiningActionResult> _advanceSite(
    MiningSiteId id, {
    required MiningSiteStage targetStage,
    required MiningActionResult? Function(
      MiningSave state,
      MiningSiteDefinition definition,
      SiteProgress progress,
    )
    advance,
    required int Function(MiningSiteDefinition definition) cost,
  }) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final activePlanetFailure = _activePlanetSiteFailure(id, candidate.state);
    if (activePlanetFailure != null) return activePlanetFailure;

    final definition = content.site(id);
    final progress = candidate.state.sites[id]!;
    final guardFailure = advance(candidate.state, definition, progress);
    if (guardFailure != null) return guardFailure;
    final price = cost(definition);
    if (candidate.state.cash < price) {
      return const MiningActionResult.failure('Not enough cash.');
    }

    final sites = <MiningSiteId, SiteProgress>{...candidate.state.sites};
    sites[id] = progress.copyWith(stage: targetStage);
    final next = candidate.state.copyWith(
      cash: candidate.state.cash - price,
      sites: sites,
    );
    await repository.save(next);
    _state = next;
    return const MiningActionResult.success();
  });

  Future<MiningActionResult> spawnRig({RigTier? tier}) =>
      _enqueueMutation(() async {
        final candidate = simulation.accrue(_state, _nowUtc().toUtc());
        final planetId = candidate.state.activePlanetId;
        final planetDocks = candidate.state.docks[planetId]!;
        DockBayId? emptyBay;
        for (final bayId in DockBayId.values) {
          if (planetDocks[bayId] == null) {
            emptyBay = bayId;
            break;
          }
        }
        if (emptyBay == null) {
          return const MiningActionResult.failure('Dock is full.');
        }

        // The nullable tier resolves after accrual against the candidate's
        // active planet: a T5 docked or placed anywhere on this planet raises
        // the default purchase to T2. An explicit tier is used exactly.
        final purchasedTier =
            tier ?? candidate.state.spawnTier(content, planetId);
        final cost = content.rigCost(planetId, purchasedTier);
        if (candidate.state.cash < cost) {
          return const MiningActionResult.failure('Not enough cash.');
        }

        final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
          for (final entry in candidate.state.docks.entries)
            entry.key: <DockBayId, RigTier?>{...entry.value},
        };
        docks[planetId]![emptyBay] = purchasedTier;
        final next = candidate.state.copyWith(
          cash: candidate.state.cash - cost,
          docks: docks,
        );
        await repository.save(next);
        _state = next;
        return MiningActionResult.success(
          dockBayId: emptyBay,
          message: '${purchasedTier.name.toUpperCase()} rig spawned.',
        );
      });

  Future<MiningActionResult> mergeDockRigs(
    DockBayId sourceBay,
    DockBayId targetBay,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    if (sourceBay == targetBay) {
      return const MiningActionResult.failure(
        'Choose two different dock bays.',
      );
    }
    final planetId = candidate.state.activePlanetId;
    final planetDocks = candidate.state.docks[planetId]!;
    final sourceTier = planetDocks[sourceBay];
    final targetTier = planetDocks[targetBay];
    if (sourceTier == null) {
      return const MiningActionResult.failure('Source dock bay is empty.');
    }
    if (targetTier == null) {
      return const MiningActionResult.failure('Target dock bay is empty.');
    }
    final mergeFailure = rigMergeFailure(sourceTier, targetTier);
    if (mergeFailure != null) {
      return MiningActionResult.failure(mergeFailure);
    }

    final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
      for (final entry in candidate.state.docks.entries)
        entry.key: <DockBayId, RigTier?>{...entry.value},
    };
    docks[planetId]![sourceBay] = null;
    docks[planetId]![targetBay] = RigTier.values[sourceTier.index + 1];
    final next = candidate.state.copyWith(docks: docks);
    await repository.save(next);
    _state = next;
    return const MiningActionResult.success();
  });

  /// The one shared successful rig arrival: commissions on a Motherlode
  /// arrival, projects exact cargo against the new capacity, awards the first
  /// mastery reward, saves once, then publishes. Move leaves [docks] untouched.
  Future<MiningActionResult> _persistRigArrival({
    required MiningSave candidate,
    required MiningSiteId siteId,
    required MiningDepositDefinition arrivedOn,
    required List<MiningRigPlacement> placements,
    Map<MiningPlanetId, Map<DockBayId, RigTier?>>? docks,
  }) async {
    final planetId = candidate.activePlanetId;
    final progress = candidate.sites[siteId]!;
    final updated = progress.copyWith(
      // Digging starts production; commissioning is reserved for arriving on
      // the Motherlode and never reverts on a later recall.
      commissioned:
          progress.commissioned ||
          bandForDeposit(arrivedOn) == MiningBand.motherlode,
      rigPlacements: placements,
    );
    final sites = <MiningSiteId, SiteProgress>{...candidate.sites};
    sites[siteId] = _projectCargo(siteId, updated, candidate.technology);
    final wasMastered = content.isPlanetMastered(
      planetId,
      _commissionedSiteIds(candidate),
    );
    final isMastered = content.isPlanetMastered(
      planetId,
      sites.entries
          .where((entry) => entry.value.commissioned)
          .map((entry) => entry.key),
    );
    final planet = content.planet(planetId);
    final masteryReward =
        !wasMastered && isMastered && planet.masteryRewardCash > 0;
    final next = candidate.copyWith(
      cash: candidate.cash + (masteryReward ? planet.masteryRewardCash : 0),
      docks: docks,
      sites: sites,
    );
    await repository.save(next);
    _state = next;
    return MiningActionResult.success(
      message: masteryReward
          ? '${planet.name.split(' ').first} mastered — '
                '+${formatMiningCash(planet.masteryRewardCash)} cash.'
          : null,
      masteredPlanetId: !wasMastered && isMastered ? planetId : null,
    );
  }

  Future<MiningActionResult> deployRig(
    DockBayId sourceBay,
    MiningSiteId siteId,
    MiningGridCell cell,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final activePlanetFailure = _activePlanetSiteFailure(
      siteId,
      candidate.state,
    );
    if (activePlanetFailure != null) return activePlanetFailure;

    final planetId = candidate.state.activePlanetId;
    final planetDocks = candidate.state.docks[planetId]!;
    final sourceTier = planetDocks[sourceBay];
    if (sourceTier == null) {
      return const MiningActionResult.failure('Dock bay is empty.');
    }
    final definition = content.site(siteId);
    final progress = candidate.state.sites[siteId]!;
    if (!progress.isBuilt) {
      return const MiningActionResult.failure('Build this site first.');
    }
    final layout = SiteMiningLayout.of(
      content: content,
      site: definition,
      progress: progress,
    );
    final placement = evaluateMiningPlacement(
      gridWidth: definition.gridWidth,
      gridHeight: definition.gridHeight,
      deposits: definition.deposits,
      occupiedRigCells: progress.rigPlacements.map(
        (placement) => placement.cell,
      ),
      candidate: cell,
      openBands: layout.openBands,
      maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
    );
    if (!placement.isAllowed) {
      final target = placement.target;
      return MiningActionResult.failure(
        placement.rejection == MiningPlacementRejection.bandLocked &&
                target != null
            ? layout.bandLockMessage(bandForDeposit(target))
            : miningPlacementRejectionMessage(placement),
      );
    }

    final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
      for (final entry in candidate.state.docks.entries)
        entry.key: <DockBayId, RigTier?>{...entry.value},
    };
    docks[planetId]![sourceBay] = null;
    return _persistRigArrival(
      candidate: candidate.state,
      siteId: siteId,
      arrivedOn: placement.target!,
      placements: [
        ...progress.rigPlacements,
        MiningRigPlacement(tier: sourceTier, cell: cell),
      ],
      docks: docks,
    );
  });

  Future<MiningActionResult> moveRig(
    MiningSiteId siteId,
    MiningGridCell from,
    MiningGridCell to,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final activePlanetFailure = _activePlanetSiteFailure(
      siteId,
      candidate.state,
    );
    if (activePlanetFailure != null) return activePlanetFailure;

    final definition = content.site(siteId);
    final progress = candidate.state.sites[siteId]!;
    if (!progress.isBuilt) {
      return const MiningActionResult.failure('Build this site first.');
    }
    final evaluation = evaluateRigMove(
      content: content,
      site: definition,
      progress: progress,
      technology: candidate.state.technology,
      from: from,
      to: to,
    );
    switch (evaluation.rejection) {
      case null:
        break;
      case RigMoveRejection.noSource:
        return const MiningActionResult.failure('Grid cell is empty.');
      case RigMoveRejection.sameCell:
        return const MiningActionResult.failure(
          'Choose a different grid cell.',
        );
      case RigMoveRejection.placement:
        final target = evaluation.target;
        return MiningActionResult.failure(
          evaluation.placement!.rejection ==
                      MiningPlacementRejection.bandLocked &&
                  target != null
              ? SiteMiningLayout.of(
                  content: content,
                  site: definition,
                  progress: progress,
                ).bandLockMessage(bandForDeposit(target))
              : miningPlacementRejectionMessage(evaluation.placement!),
        );
      case RigMoveRejection.cargo:
        return const MiningActionResult.failure(
          'Sell cargo before moving this rig.',
        );
    }
    return _persistRigArrival(
      candidate: candidate.state,
      siteId: siteId,
      arrivedOn: evaluation.target!,
      placements: evaluation.placements!,
    );
  });

  Future<MiningActionResult> mergePlacedRigs(
    MiningSiteId siteId,
    MiningGridCell from,
    MiningGridCell to,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final activePlanetFailure = _activePlanetSiteFailure(
      siteId,
      candidate.state,
    );
    if (activePlanetFailure != null) return activePlanetFailure;

    final definition = content.site(siteId);
    final progress = candidate.state.sites[siteId]!;
    if (!progress.isBuilt) {
      return const MiningActionResult.failure('Build this site first.');
    }
    final evaluation = evaluateRigMerge(
      content: content,
      site: definition,
      progress: progress,
      technology: candidate.state.technology,
      from: from,
      to: to,
    );
    final failure = evaluation.failure;
    if (failure != null) {
      return MiningActionResult.failure(failure);
    }
    final sites = <MiningSiteId, SiteProgress>{...candidate.state.sites};
    sites[siteId] = _projectCargo(
      siteId,
      progress.copyWith(rigPlacements: evaluation.placements),
      candidate.state.technology,
    );
    final next = candidate.state.copyWith(sites: sites);
    await repository.save(next);
    _state = next;
    return const MiningActionResult.success();
  });

  Future<MiningActionResult> recallRig(
    MiningSiteId siteId,
    MiningGridCell cell,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final activePlanetFailure = _activePlanetSiteFailure(
      siteId,
      candidate.state,
    );
    if (activePlanetFailure != null) return activePlanetFailure;

    final progress = candidate.state.sites[siteId]!;
    final placementIndex = progress.rigPlacements.indexWhere(
      (placement) => placement.cell == cell,
    );
    if (placementIndex < 0) {
      return const MiningActionResult.failure('Grid cell is empty.');
    }

    final planetId = candidate.state.activePlanetId;
    final planetDocks = candidate.state.docks[planetId]!;
    DockBayId? emptyBay;
    for (final bayId in DockBayId.values) {
      if (planetDocks[bayId] == null) {
        emptyBay = bayId;
        break;
      }
    }
    if (emptyBay == null) {
      return const MiningActionResult.failure('Dock is full.');
    }

    final tier = progress.rigPlacements[placementIndex].tier;
    final postRecallCapacity = content.effectiveSiteCapacity(
      siteId,
      miningRigContributions(
        site: content.site(siteId),
        placements: progress.rigPlacements,
        excludingCell: cell,
      ),
      candidate.state.technology.logistics,
    );
    if (progress.cargoExceeds(postRecallCapacity)) {
      return const MiningActionResult.failure(
        'Sell cargo before recalling this rig.',
      );
    }

    final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
      for (final entry in candidate.state.docks.entries)
        entry.key: <DockBayId, RigTier?>{...entry.value},
    };
    docks[planetId]![emptyBay] = tier;
    final sites = <MiningSiteId, SiteProgress>{...candidate.state.sites};
    final recalled = progress.copyWith(
      rigPlacements: [
        for (var i = 0; i < progress.rigPlacements.length; i++)
          if (i != placementIndex) progress.rigPlacements[i],
      ],
    );
    sites[siteId] = progress.cargoRemainder == null
        ? recalled
        : recalled.withAccruedCargo(
            progress.exactStoredAmount,
            postRecallCapacity,
          );
    final next = candidate.state.copyWith(docks: docks, sites: sites);
    await repository.save(next);
    _state = next;
    return const MiningActionResult.success();
  });

  Future<MiningActionResult> upgradePlacedRig(
    DockBayId sourceBay,
    MiningSiteId siteId,
    MiningGridCell cell,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final activePlanetFailure = _activePlanetSiteFailure(
      siteId,
      candidate.state,
    );
    if (activePlanetFailure != null) return activePlanetFailure;

    final planetId = candidate.state.activePlanetId;
    final planetDocks = candidate.state.docks[planetId]!;
    final sourceTier = planetDocks[sourceBay];
    if (sourceTier == null) {
      return const MiningActionResult.failure('Dock bay is empty.');
    }
    final progress = candidate.state.sites[siteId]!;
    final placementIndex = progress.rigPlacements.indexWhere(
      (placement) => placement.cell == cell,
    );
    if (placementIndex < 0) {
      return const MiningActionResult.failure('Grid cell is empty.');
    }
    final placedTier = progress.rigPlacements[placementIndex].tier;
    final mergeFailure = rigMergeFailure(sourceTier, placedTier);
    if (mergeFailure != null) {
      return MiningActionResult.failure(mergeFailure);
    }

    final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
      for (final entry in candidate.state.docks.entries)
        entry.key: <DockBayId, RigTier?>{...entry.value},
    };
    docks[planetId]![sourceBay] = null;
    final sites = <MiningSiteId, SiteProgress>{...candidate.state.sites};
    final upgraded = progress.copyWith(
      rigPlacements: [
        for (var i = 0; i < progress.rigPlacements.length; i++)
          if (i == placementIndex)
            MiningRigPlacement(
              tier: RigTier.values[placedTier.index + 1],
              cell: cell,
            )
          else
            progress.rigPlacements[i],
      ],
    );
    sites[siteId] = _projectCargo(siteId, upgraded, candidate.state.technology);
    final next = candidate.state.copyWith(docks: docks, sites: sites);
    await repository.save(next);
    _state = next;
    return const MiningActionResult.success();
  });

  Future<MiningActionResult> purchaseTechnology(
    TechnologyTrack track,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final currentLevel = candidate.state.technology.levelFor(track);

    if (currentLevel >= MiningContentRegistry.maxTechnologyLevel) {
      return const MiningActionResult.failure('Technology is at max level.');
    }
    final gateSite = MiningContentRegistry.technologySiteGates[currentLevel];
    if (!candidate.state.sites[gateSite]!.isBuilt) {
      return MiningActionResult.failure(
        technologyGateUnlockMessage(
          content,
          gateSite,
          candidate.state.unlockedPlanetIds,
        ),
      );
    }
    final cost = MiningContentRegistry.technologyCosts[currentLevel];
    if (candidate.state.cash < cost) {
      return const MiningActionResult.failure('Not enough cash.');
    }

    final technology = candidate.state.technology.withLevel(
      track,
      currentLevel + 1,
    );
    final next = candidate.state.copyWith(
      cash: candidate.state.cash - cost,
      technology: technology,
      sites: track != TechnologyTrack.logistics
          ? null
          : {
              for (final entry in candidate.state.sites.entries)
                entry.key: _projectCargo(entry.key, entry.value, technology),
            },
    );
    await repository.save(next);
    _state = next;
    return const MiningActionResult.success();
  });

  SiteProgress _projectCargo(
    MiningSiteId id,
    SiteProgress progress,
    TechnologyLevels technology,
  ) => progress.cargoRemainder == null
      ? progress
      : progress.withAccruedCargo(
          progress.exactStoredAmount,
          content.effectiveSiteCapacity(
            id,
            miningRigContributions(
              site: content.site(id),
              placements: progress.rigPlacements,
            ),
            technology.logistics,
          ),
        );

  Future<MiningActionResult> surveyPlanet(MiningPlanetId id) =>
      _enqueueMutation(() async {
        final candidate = simulation.accrue(_state, _nowUtc().toUtc());
        final definition = content.planet(id);
        if (candidate.state.unlockedPlanetIds.contains(id)) {
          return const MiningActionResult.failure('Planet already unlocked.');
        }
        if (candidate.state.surveyedPlanetIds.contains(id)) {
          return const MiningActionResult.failure('Planet already surveyed.');
        }
        if (!content.hasRouteToAny(id, candidate.state.unlockedPlanetIds)) {
          return const MiningActionResult.failure(
            'No route to this planet yet.',
          );
        }
        if (candidate.state.cash < definition.surveyCost) {
          return const MiningActionResult.failure('Not enough cash.');
        }

        final next = candidate.state.copyWith(
          cash: candidate.state.cash - definition.surveyCost,
          surveyedPlanetIds: {...candidate.state.surveyedPlanetIds, id},
        );
        await repository.save(next);
        _state = next;
        return const MiningActionResult.success();
      });

  Future<MiningActionResult> unlockPlanet(MiningPlanetId id) =>
      _enqueueMutation(() async {
        final candidate = simulation.accrue(_state, _nowUtc().toUtc());
        final definition = content.planet(id);

        if (candidate.state.unlockedPlanetIds.contains(id)) {
          return const MiningActionResult.failure('Planet already unlocked.');
        }
        final requiredMasteryPlanetId =
            definition.unlockRequiredMasteryPlanetId;
        if (requiredMasteryPlanetId == null) {
          return const MiningActionResult.failure('Planet cannot be unlocked.');
        }
        if (!candidate.state.surveyedPlanetIds.contains(id)) {
          return const MiningActionResult.failure('Survey the planet first.');
        }
        if (!content.isPlanetMastered(
          requiredMasteryPlanetId,
          _commissionedSiteIds(candidate.state),
        )) {
          return MiningActionResult.failure(
            'Commission every ${content.planet(requiredMasteryPlanetId).name} '
            'site first.',
          );
        }
        if (candidate.state.technology.surveying <
            definition.unlockRequiredSurveyingLevel) {
          return MiningActionResult.failure(
            'Requires Surveying ${definition.unlockRequiredSurveyingLevel}.',
          );
        }
        if (candidate.state.cash < definition.unlockCashCost) {
          return const MiningActionResult.failure('Not enough cash.');
        }

        final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
          for (final entry in candidate.state.docks.entries)
            entry.key: <DockBayId, RigTier?>{...entry.value},
        };
        docks[id] = {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: RigTier.t1,
          DockBayId.b3: null,
          DockBayId.b4: null,
        };
        final sites = <MiningSiteId, SiteProgress>{...candidate.state.sites};
        final firstSite = definition.sites.first;
        sites[firstSite.id] = sites[firstSite.id]!.copyWith(
          stage: MiningSiteStage.built,
        );
        final next = candidate.state.copyWith(
          cash: candidate.state.cash - definition.unlockCashCost,
          unlockedPlanetIds: {...candidate.state.unlockedPlanetIds, id},
          surveyedPlanetIds: {...candidate.state.surveyedPlanetIds}..remove(id),
          activePlanetId: id,
          docks: docks,
          sites: sites,
        );
        await repository.save(next);
        _state = next;
        return const MiningActionResult.success();
      });

  Future<MiningActionResult> switchPlanet(MiningPlanetId id) =>
      _enqueueMutation(() async {
        if (!_state.unlockedPlanetIds.contains(id)) {
          return const MiningActionResult.failure('Planet is locked.');
        }
        final candidate = simulation.accrue(_state, _nowUtc().toUtc());
        if (candidate.state.activePlanetId == id) {
          return const MiningActionResult.failure('Planet is already active.');
        }

        final next = candidate.state.copyWith(activePlanetId: id);
        await repository.save(next);
        _state = next;
        return const MiningActionResult.success();
      });

  Future<MiningActionResult> setKeepThreshold(
    ResourceType resource,
    int? keep,
  ) => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    if (!discoveredResources(
      content,
      candidate.state.sites,
    ).contains(resource)) {
      return const MiningActionResult.failure('Resource not discovered.');
    }
    if (keep != null && keep < 0) {
      return const MiningActionResult.failure('Keep must be zero or more.');
    }

    final next = candidate.state.copyWith(
      keep: <ResourceType, int?>{...candidate.state.keep, resource: keep},
    );
    await repository.save(next);
    _state = next;
    return const MiningActionResult.success();
  });

  Future<MiningSaleResult> sellAllCargo() => _enqueueMutation(() async {
    final candidate = simulation.accrue(_state, _nowUtc().toUtc());
    final plan = MiningSalePlan.of(content, candidate.state);
    if (plan.isEmpty) {
      return const MiningSaleResult.failure('No cargo to sell.');
    }
    if (plan.hasUnrepresentableStock) {
      return const MiningSaleResult.failure(
        'Stock balance cannot hold this sale.',
      );
    }

    final sites = <MiningSiteId, SiteProgress>{...candidate.state.sites};
    for (final planetId in MiningPlanetId.values) {
      if (!candidate.state.unlockedPlanetIds.contains(planetId)) continue;
      for (final definition in content.planet(planetId).sites) {
        final progress = sites[definition.id]!;
        if (progress.storedAmount <= 0 && progress.cargoRemainder == null) {
          continue;
        }
        sites[definition.id] = progress.copyWith(storedAmount: 0);
      }
    }

    final cashAfter = BigInt.from(candidate.state.cash) + plan.exactRevenue;
    if (cashAfter.isNegative || cashAfter > _maxCash) {
      return const MiningSaleResult.failure(
        'Cash balance cannot hold this sale.',
      );
    }

    final next = candidate.state.copyWith(
      cash: cashAfter.toInt(),
      sites: sites,
      stock: plan.stockAfter,
    );
    await repository.save(next);
    _state = next;
    return MiningSaleResult.success(
      revenue: plan.revenue,
      sold: plan.sold,
      kept: plan.kept,
    );
  });

  /// Resets the run: cargo, technology, rigs, planets, and cash return to a
  /// fresh initial state and only [MiningSave.relaunchCount] carries over.
  Future<MiningActionResult> relaunch() => _enqueueMutation(() async {
    // Mastery only depends on commissioned flags, which accrual never
    // changes, and the accrued state is discarded by the reset anyway.
    if (!content.isPlanetMastered(
      content.finalPlanetId,
      _commissionedSiteIds(_state),
    )) {
      return MiningActionResult.failure(
        'Master ${content.planet(content.finalPlanetId).name} first.',
      );
    }
    final next = MiningSave.initial(
      nowUtc: _nowUtc().toUtc(),
      relaunchCount: _state.relaunchCount + 1,
    );
    await repository.save(next);
    _state = next;
    final n = next.relaunchCount;
    // formatSaleMultiplier includes the × sign.
    return MiningActionResult.success(
      message:
          'Relaunch $n — sales '
          '${formatSaleMultiplier(MiningContentRegistry.saleMultiplier(n))}.',
    );
  });

  Future<void> checkpoint({bool accrue = true, DateTime? atUtc}) {
    final boundary = (atUtc ?? _nowUtc()).toUtc();
    return _enqueueMutation(() async {
      final next = accrue ? simulation.accrue(_state, boundary).state : _state;
      await repository.save(next);
      _state = next;
    });
  }

  /// Accrues to [atUtc] captured when the resume event arrived, not when the
  /// queued mutation drains. A zero-production segment still returns its
  /// elapsed time so the shell can aggregate interrupted away reports.
  Future<OfflineProductionSummary?> resume({DateTime? atUtc}) {
    final boundary = (atUtc ?? _nowUtc()).toUtc();
    return _enqueueMutation(() async {
      final accrued = simulation.accrue(_state, boundary);
      _state = accrued.state;
      final pending = _pendingReturnSummary;
      _pendingReturnSummary = null;
      final summary = mergeOfflineProductionSummaries(pending, accrued.summary);
      if (summary == null ||
          (summary.elapsedAway <= Duration.zero &&
              summary.totalProduced <= 0)) {
        return null;
      }
      return summary;
    });
  }
}
