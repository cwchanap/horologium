import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_mining_layout.dart';

class OfflineProductionSummary {
  const OfflineProductionSummary({
    required this.elapsedAway,
    required this.elapsedUsed,
    required this.produced,
    required this.productionByPlanet,
    required this.fullSites,
    required this.wasOfflineCapped,
    this.openedBands = const {},
  });

  final Duration elapsedAway;
  final Duration elapsedUsed;
  final Map<ResourceType, double> produced;
  final Map<MiningPlanetId, Map<ResourceType, double>> productionByPlanet;
  final Set<MiningSiteId> fullSites;
  final bool wasOfflineCapped;

  /// The deepest band each site opened inside this window (depth never
  /// relocks). Presentation only.
  final Map<MiningSiteId, MiningBand> openedBands;

  double get totalProduced =>
      produced.values.fold(0, (sum, value) => sum + value);
}

class AccrualResult {
  const AccrualResult({required this.state, required this.summary});
  final MiningSave state;
  final OfflineProductionSummary summary;
}

/// Sums two away-production reports (elapsed, used time, ore, per-planet ore,
/// full sites and cap history) without changing saved state. A zero-ore
/// segment still contributes its elapsed time.
OfflineProductionSummary? mergeOfflineProductionSummaries(
  OfflineProductionSummary? first,
  OfflineProductionSummary? second,
) {
  if (first == null) return second;
  if (second == null) return first;
  final produced = <ResourceType, double>{...first.produced};
  for (final entry in second.produced.entries) {
    produced[entry.key] = (produced[entry.key] ?? 0) + entry.value;
  }
  final byPlanet = <MiningPlanetId, Map<ResourceType, double>>{
    for (final entry in first.productionByPlanet.entries)
      entry.key: {...entry.value},
  };
  for (final entry in second.productionByPlanet.entries) {
    final planet = byPlanet.putIfAbsent(entry.key, () => {});
    for (final resource in entry.value.entries) {
      planet[resource.key] = (planet[resource.key] ?? 0) + resource.value;
    }
  }
  return OfflineProductionSummary(
    elapsedAway: first.elapsedAway + second.elapsedAway,
    elapsedUsed: first.elapsedUsed + second.elapsedUsed,
    produced: produced,
    productionByPlanet: byPlanet,
    fullSites: {...first.fullSites, ...second.fullSites},
    wasOfflineCapped: first.wasOfflineCapped || second.wasOfflineCapped,
    // The second window starts where the first ended, so its band is deeper.
    openedBands: {...first.openedBands, ...second.openedBands},
  );
}

/// One pure site advance over a closed UTC window.
class SiteAdvanceResult {
  const SiteAdvanceResult({
    required this.site,
    required this.produced,
    required this.capacity,
    this.firstFullAtUtc,
  });

  final SiteProgress site;

  /// Ore produced inside the window, already clamped to free cargo.
  final double produced;

  /// Weighted storage capacity the kernel used for this advance; zero on the
  /// no-work early returns. Accrual reuses it instead of resolving adjacency
  /// again for its full-site summary.
  final double capacity;

  /// The instant cargo first reaches capacity inside the window, or null when
  /// the site starts full or does not fill. An ordinary advance still returns
  /// [site] advanced to the window end so refill state stays canonical; a
  /// projection-only advance returns the unchanged input because only this
  /// instant is consumed.
  final DateTime? firstFullAtUtc;
}

final _microsPerSecond = MiningAmount.integer(Duration.microsecondsPerSecond);

/// Dart's last representable UTC instant. No later timestamp can exist, so a
/// projection horizon or refill deadline that would pass it saturates here;
/// the unavoidable edge is that a mine depleted in the final two hours of the
/// calendar range refills early at this boundary.
final _maxUtc = DateTime.fromMicrosecondsSinceEpoch(
  8640000000000000000,
  isUtc: true,
);

/// [from] plus [duration], saturating at [_maxUtc]. Comparing first instead of
/// catching keeps this working where `DateTime.add` reports an out-of-range
/// result differently (the web runtime throws `ArgumentError`).
DateTime _utcAtMost(DateTime from, Duration duration) =>
    from.isAfter(_maxUtc.subtract(duration)) ? _maxUtc : from.add(duration);

class MiningSimulation {
  const MiningSimulation(this.content);
  final MiningContentRegistry content;

  /// Debug-only count of forward projections, so tests can assert that
  /// surfaces which show no Site Deck cards never run one. Gameplay never
  /// reads it, and release assertions strip the increment.
  static int debugProjectionCount = 0;

  /// Advances one unlocked site deterministically over `[fromUtc, toUtc]`.
  ///
  /// Rigs are grouped once by their unique adjacent authored deposit. Working
  /// rigs (unlimited or positive HP, with free storage) feed the existing
  /// [MiningContentRegistry.effectiveSiteRate] in original placement order;
  /// each finite mine drains its own rigs at [mineDrainPerSecond]. The loop
  /// advances between actual depletion, refill and cargo-fill boundaries, so
  /// its cost follows events rather than seconds. Refills run even with no rigs
  /// or full storage, and locked sites are the caller's responsibility.
  ///
  /// With [projectionOnly], the same event loop stops at the first fill and
  /// returns the unchanged [progress] (with only [SiteAdvanceResult.firstFullAtUtc]
  /// meaningful) instead of processing later refills and building a snapshot
  /// the projection caller would discard. No fill likewise returns [progress]
  /// rather than the discarded end-of-horizon snapshot. Ordinary accrual keeps
  /// advancing to the window end, including refills due after a fill.
  SiteAdvanceResult advanceSite({
    required MiningSiteDefinition site,
    required SiteProgress progress,
    required TechnologyLevels technology,
    required DateTime fromUtc,
    required DateTime toUtc,
    bool projectionOnly = false,
  }) {
    final from = fromUtc.toUtc();
    final to = toUtc.toUtc();
    if (!to.isAfter(from)) {
      return SiteAdvanceResult(site: progress, produced: 0, capacity: 0);
    }
    final rigs = progress.rigPlacements;
    final hasRefillInWindow = progress.mines.any((mine) {
      final deadline = mine.refillAtUtc;
      return deadline != null && !deadline.isAfter(to);
    });
    if (rigs.isEmpty && !hasRefillInWindow) {
      return SiteAdvanceResult(site: progress, produced: 0, capacity: 0);
    }

    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final capacity = content.effectiveSiteCapacity(
      site.id,
      layout.rigContributions,
      technology.logistics,
    );
    if (progress.storedAmount >= capacity) {
      if (!hasRefillInWindow || projectionOnly) {
        return SiteAdvanceResult(
          site: progress,
          produced: 0,
          capacity: capacity,
        );
      }
      return SiteAdvanceResult(
        site: progress.copyWith(
          mines: _restoreDueMines(progress.mines, (d) => !d.isAfter(to))!,
        ),
        produced: 0,
        capacity: capacity,
      );
    }
    final planetId = content.planetForSite(site.id);
    final extraction = technology.extraction;
    final maxHp = layout.maxHp;
    final mines = [...progress.mines];
    final hp = [
      for (var i = 0; i < maxHp.length; i++)
        if (maxHp[i] case final max?)
          _exact(mines[i].remainingHp ?? max, mines[i].hpRemainder)
        else
          null,
    ];
    final dirtyHp = <int>{};
    final rigMineIndex = layout.rigMineIndex;
    final cap = MiningAmount.decimal(capacity);
    final initialStored = progress.exactStoredAmount;
    var stored = initialStored;
    final end = MiningAmount.integer(to.difference(from).inMicroseconds);
    var cursor = MiningAmount.zero;
    DateTime? firstFullAtUtc;

    DateTime timestamp() => from.add(Duration(microseconds: cursor.ceil()));

    // A deadline past the window is not due and a deadline before it is
    // already due. Checking the window bounds first also keeps the exact
    // subtraction inside the integer range: the raw difference between two
    // saved timestamps at opposite ends of Dart's range overflows.
    final beyondEnd = end + MiningAmount.integer(1);
    MiningAmount offset(DateTime time) => time.isAfter(to)
        ? beyondEnd
        : time.isAfter(from)
        ? MiningAmount.integer(time.difference(from).inMicroseconds)
        : MiningAmount.zero;
    while (true) {
      var boundary = end;
      for (var i = 0; i < mines.length; i++) {
        final deadline = mines[i].refillAtUtc;
        if (deadline == null) continue;
        final refill = offset(deadline);
        if (refill <= cursor) {
          mines[i] = _refilled(mines[i]);
          hp[i] = MiningAmount.decimal(maxHp[i]!);
          dirtyHp.add(i);
        } else if (refill < boundary) {
          boundary = refill;
        }
      }
      if (cursor == end) break;
      final free = cap - stored;
      final workingContributions = <MiningRigContribution>[];
      final drains = <int, double>{};
      if (free.isPositive) {
        for (var i = 0; i < rigs.length; i++) {
          final index = rigMineIndex[i];
          if (index < 0 || hp[index]?.isZero == true) continue;
          workingContributions.add(layout.rigContributions[i]);
          if (hp[index] != null) {
            drains[index] =
                (drains[index] ?? 0) +
                content.mineDrainPerSecond(planetId, rigs[i].tier, extraction);
          }
        }
      }
      if (workingContributions.isEmpty) {
        cursor = boundary;
        continue;
      }
      final rate =
          MiningAmount.decimal(
            content.effectiveSiteRate(
              site.id,
              workingContributions,
              extraction,
            ),
          ) /
          _microsPerSecond;
      final drainRates = {
        for (final entry in drains.entries)
          entry.key: MiningAmount.decimal(entry.value) / _microsPerSecond,
      };
      final depletion = <int, MiningAmount>{};
      for (final entry in drainRates.entries) {
        final dryAt = cursor + hp[entry.key]! / entry.value;
        depletion[entry.key] = dryAt;
        if (dryAt < boundary) boundary = dryAt;
      }
      final fill = rate.isPositive ? cursor + free / rate : null;
      if (fill != null && fill < boundary) boundary = fill;
      final dt = boundary - cursor;
      cursor = boundary;
      final filled = fill == cursor;
      if (filled) {
        stored = cap;
        firstFullAtUtc = timestamp();
        if (projectionOnly) {
          return SiteAdvanceResult(
            site: progress,
            produced: 0,
            capacity: capacity,
            firstFullAtUtc: firstFullAtUtc,
          );
        }
      } else {
        stored += rate * dt;
      }
      for (final entry in drainRates.entries) {
        final i = entry.key;
        final dryAt = depletion[i]!;
        if (dryAt == cursor) {
          hp[i] = MiningAmount.zero;
          mines[i] = mines[i].copyWith(
            remainingHp: 0,
            refillAtUtc: _utcAtMost(
              timestamp(),
              MiningContentRegistry.mineRefillDuration,
            ),
            everExhausted: true,
          );
          dirtyHp.add(i);
        } else if (dt.isPositive) {
          hp[i] = hp[i]! - entry.value * dt;
          dirtyHp.add(i);
        }
      }
    }

    if (projectionOnly) {
      return SiteAdvanceResult(site: progress, produced: 0, capacity: capacity);
    }
    final cargoChanged = stored != initialStored;
    if (!cargoChanged && dirtyHp.isEmpty) {
      return SiteAdvanceResult(site: progress, produced: 0, capacity: capacity);
    }
    for (final i in dirtyHp) {
      final exact = hp[i]!;
      final max = maxHp[i]!;
      if (exact.isZero || exact == MiningAmount.decimal(max)) continue;
      final projected = exact.projectBelow(max);
      mines[i] = mines[i].copyWith(
        remainingHp: projected,
        hpRemainder: _remainder(exact, projected),
      );
    }
    final updated = cargoChanged
        ? progress.withAccruedCargo(stored, capacity)
        : progress;
    return SiteAdvanceResult(
      site: dirtyHp.isEmpty ? updated : updated.copyWith(mines: mines),
      produced: (stored - initialStored).toDouble(),
      capacity: capacity,
      firstFullAtUtc: firstFullAtUtc,
    );
  }

  /// Earliest wait from [anchorUtc] until [progress] reaches its current
  /// capacity, or null when no fill lands inside the shared 24h offline
  /// horizon. Projects the complete immutable snapshot (exact remainders
  /// included) through [advanceSite], so depletion, refill, cargo bounds and
  /// the capacity/full early returns all match real accrual; nothing is
  /// accrued, mutated or persisted. Locked sites and sites without rigs return
  /// null.
  Duration? projectTimeToFull({
    required MiningSiteDefinition site,
    required SiteProgress progress,
    required TechnologyLevels technology,
    required DateTime anchorUtc,
  }) {
    assert(() {
      debugProjectionCount++;
      return true;
    }());
    if (!progress.unlocked || progress.rigPlacements.isEmpty) return null;
    final anchor = anchorUtc.toUtc();
    final firstFullAtUtc = advanceSite(
      site: site,
      progress: progress,
      technology: technology,
      fromUtc: anchor,
      toUtc: _utcAtMost(anchor, MiningContentRegistry.offlineAccrualCap),
      projectionOnly: true,
    ).firstFullAtUtc;
    return firstFullAtUtc?.difference(anchor);
  }

  AccrualResult accrue(MiningSave state, DateTime nowUtc) {
    final now = nowUtc.toUtc();
    const offlineCap = MiningContentRegistry.offlineAccrualCap;
    // Compare before subtracting: DateTime.difference wraps when the span does
    // not fit in a Duration (a save stamped near an extreme instant). A
    // negative result past this guard is a wrapped span, not a future stamp.
    final rawElapsed = now.isBefore(state.lastAccruedAtUtc)
        ? Duration.zero
        : now.difference(state.lastAccruedAtUtc);
    final wrapped = rawElapsed.isNegative;
    if (!wrapped && rawElapsed <= Duration.zero) {
      return AccrualResult(
        state: state,
        summary: const OfflineProductionSummary(
          elapsedAway: Duration.zero,
          elapsedUsed: Duration.zero,
          produced: {},
          productionByPlanet: {},
          fullSites: {},
          wasOfflineCapped: false,
        ),
      );
    }

    final capped = wrapped || rawElapsed > offlineCap;
    final elapsed = capped ? offlineCap : rawElapsed;
    final windowStart = state.lastAccruedAtUtc;
    final windowEnd = _utcAtMost(windowStart, elapsed);
    final produced = <ResourceType, double>{};
    final producedByPlanet = <MiningPlanetId, Map<ResourceType, double>>{};
    final full = <MiningSiteId>{};
    final openedBands = <MiningSiteId, MiningBand>{};
    final sites = <MiningSiteId, SiteProgress>{...state.sites};

    for (final entry in content.planets.entries) {
      if (!state.unlockedPlanetIds.contains(entry.key)) continue;
      final planetId = entry.key;
      for (final definition in content.planet(planetId).sites) {
        final progress = sites[definition.id]!;
        if (!progress.unlocked) continue;
        final advance = advanceSite(
          site: definition,
          progress: progress,
          technology: state.technology,
          fromUtc: windowStart,
          toUtc: windowEnd,
        );
        var siteProgress = advance.site;
        if (capped) {
          final restored = _restoreDueMines(
            siteProgress.mines,
            (deadline) => !deadline.isAfter(now),
          );
          if (restored != null) {
            siteProgress = siteProgress.copyWith(mines: restored);
          }
        }
        sites[definition.id] = siteProgress;
        final depthAfter = SiteMiningLayout.openBandsOf(
          site: definition,
          progress: siteProgress,
        );
        if (depthAfter >
            SiteMiningLayout.openBandsOf(
              site: definition,
              progress: progress,
            )) {
          openedBands[definition.id] = MiningBand.values[depthAfter - 1];
        }
        final deployed = progress.rigPlacements;
        if (deployed.isNotEmpty) {
          produced.update(
            definition.resource,
            (value) => value + advance.produced,
            ifAbsent: () => advance.produced,
          );
          producedByPlanet
              .putIfAbsent(planetId, () => <ResourceType, double>{})
              .update(
                definition.resource,
                (value) => value + advance.produced,
                ifAbsent: () => advance.produced,
              );
        }
        final capacity = advance.capacity;
        if (capacity > 0 && siteProgress.storedAmount >= capacity) {
          full.add(definition.id);
        }
      }
    }

    return AccrualResult(
      state: state.copyWith(lastAccruedAtUtc: now, sites: sites),
      summary: OfflineProductionSummary(
        elapsedAway: wrapped ? offlineCap : rawElapsed,
        elapsedUsed: elapsed,
        produced: Map.unmodifiable(produced),
        productionByPlanet:
            Map.unmodifiable(<MiningPlanetId, Map<ResourceType, double>>{
              for (final entry in producedByPlanet.entries)
                entry.key: Map.unmodifiable(entry.value),
            }),
        fullSites: Set.unmodifiable(full),
        wasOfflineCapped: capped,
        openedBands: Map.unmodifiable(openedBands),
      ),
    );
  }
}

List<MineProgress>? _restoreDueMines(
  List<MineProgress> mines,
  bool Function(DateTime deadline) isDue,
) {
  List<MineProgress>? restoredMines;
  for (var index = 0; index < mines.length; index++) {
    final deadline = mines[index].refillAtUtc;
    if (deadline != null && isDue(deadline)) {
      restoredMines ??= List<MineProgress>.of(mines);
      restoredMines[index] = _refilled(mines[index]);
    }
  }
  return restoredMines;
}

MineProgress _refilled(MineProgress mine) =>
    mine.copyWith(remainingHp: null, refillAtUtc: null);

MiningAmount _exact(double value, MiningAmount? remainder) {
  final base = MiningAmount.decimal(value);
  return remainder == null ? base : base + remainder;
}

MiningAmount? _remainder(MiningAmount exact, double projected) {
  final remainder = exact - MiningAmount.decimal(projected);
  return remainder.isZero ? null : remainder;
}
