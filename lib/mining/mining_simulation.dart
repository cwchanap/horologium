import 'dart:math' as math;

import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';

class OfflineProductionSummary {
  const OfflineProductionSummary({
    required this.elapsedAway,
    required this.elapsedUsed,
    required this.produced,
    required this.productionByPlanet,
    required this.fullSites,
    required this.wasOfflineCapped,
  });

  final Duration elapsedAway;
  final Duration elapsedUsed;
  final Map<ResourceType, double> produced;
  final Map<MiningPlanetId, Map<ResourceType, double>> productionByPlanet;
  final Set<MiningSiteId> fullSites;
  final bool wasOfflineCapped;

  double get totalProduced =>
      produced.values.fold(0, (sum, value) => sum + value);
}

class AccrualResult {
  const AccrualResult({required this.state, required this.summary});
  final MiningSave state;
  final OfflineProductionSummary summary;
}

/// One pure site advance over a closed UTC window.
class SiteAdvanceResult {
  const SiteAdvanceResult({
    required this.site,
    required this.produced,
    this.firstFullAtUtc,
  });

  final SiteProgress site;

  /// Ore produced inside the window, already clamped to free cargo.
  final double produced;

  /// The instant cargo first reaches capacity inside the window, or null when
  /// the site starts full or does not fill. The returned [site] is still
  /// advanced to the window end so refill state stays canonical; the instant
  /// lets callers project time-to-full from this same event routine.
  final DateTime? firstFullAtUtc;
}

/// Floating-point guard for deciding whether a physical event belongs to the
/// current window and whether a refill deadline has arrived. This is far below
/// one microsecond: event order and drain duration come from physical times,
/// not from the microsecond ceiling used for reported timestamps.
const double _eventToleranceSeconds = 1e-12;

/// Grouping tolerance for physically simultaneous events. Cargo and HP are
/// updated separately, so long partitioned runs accumulate enough rounding to
/// separate mathematically tied fill/depletion boundaries. This scales with
/// the event time while staying far below the 0.5 us distinction the ordered
/// event tests require.
double _simultaneousToleranceSeconds(double duration) =>
    1e-8 + 1e-12 * duration;

/// Absorbs accumulated floating-point addition error when a physical event
/// time is converted to the microsecond ceiling written to the save.
const double _timestampToleranceMicros = 1e-6;

class MiningSimulation {
  const MiningSimulation(this.content);
  final MiningContentRegistry content;

  /// Advances one unlocked site deterministically over `[fromUtc, toUtc]`.
  ///
  /// Rigs are grouped once by their unique adjacent authored deposit. Working
  /// rigs (unlimited or positive HP, with free storage) feed the existing
  /// [MiningContentRegistry.effectiveSiteRate] in original placement order;
  /// each finite mine drains its own rigs at [mineDrainPerSecond]. The loop
  /// advances between actual depletion, refill and cargo-fill boundaries, so
  /// its cost follows events rather than seconds. Refills run even with no rigs
  /// or full storage, and locked sites are the caller's responsibility.
  SiteAdvanceResult advanceSite({
    required MiningSiteDefinition site,
    required SiteProgress progress,
    required TechnologyLevels technology,
    required DateTime fromUtc,
    required DateTime toUtc,
  }) {
    final from = fromUtc.toUtc();
    final to = toUtc.toUtc();
    if (!to.isAfter(from)) {
      return SiteAdvanceResult(site: progress, produced: 0);
    }
    final rigs = progress.rigPlacements;
    final hasRefillInWindow = progress.mines.any((mine) {
      final deadline = mine.refillAtUtc;
      return deadline != null && !deadline.isAfter(to);
    });
    if (rigs.isEmpty && !hasRefillInWindow) {
      return SiteAdvanceResult(site: progress, produced: 0);
    }

    final deposits = site.deposits;
    final extraction = technology.extraction;
    final maxHp = <double?>[
      for (var index = 0; index < deposits.length; index++)
        content.maxMineHp(site.id, index),
    ];
    var mines = List<MineProgress>.of(progress.mines);
    final effectiveHp = <double?>[
      for (var index = 0; index < deposits.length; index++)
        maxHp[index] == null
            ? null
            : (mines[index].remainingHp ?? maxHp[index]),
    ];
    // An invalid placement is rejected at the save boundary; skip it
    // defensively if one still reaches the kernel.
    final rigMineIndex = <int>[
      for (final placement in rigs)
        switch (uniqueAdjacentDeposit(
          deposits: deposits,
          cell: placement.cell,
        )) {
          final deposit? => deposits.indexOf(deposit),
          null => -1,
        },
    ];
    final capacity = content.effectiveSiteCapacity(
      site.id,
      rigs.map((placement) => placement.tier),
      technology.logistics,
    );
    var stored = progress.storedAmount;
    var produced = 0.0;
    DateTime? firstFullAtUtc;
    // Reported timestamps are anchored at the window origin or the most recent
    // refill deadline (an exact integer microsecond), and only the local event
    // offset is ceiled. This keeps late fill/depletion timestamps exact across
    // partitioning instead of accumulating error from a large elapsed value.
    var anchor = from;
    var elapsedSeconds = 0.0;
    var changed = false;

    while (true) {
      // Resolve every refill whose physical deadline has arrived, and update
      // effective HP only for those restored indexes. Other finite mines keep
      // their working HP and their future deadlines.
      DateTime? latestRestored;
      final restored = _restoreDueMines(mines, (deadline) {
        final relative =
            deadline.difference(anchor).inMicroseconds /
            Duration.microsecondsPerSecond;
        final due = relative <= elapsedSeconds + _eventToleranceSeconds;
        if (due &&
            (latestRestored == null || deadline.isAfter(latestRestored!))) {
          latestRestored = deadline;
        }
        return due;
      });
      if (restored != null) {
        mines = restored.mines;
        for (final index in restored.restored) {
          final authored = maxHp[index];
          if (authored != null) effectiveHp[index] = authored;
        }
        changed = true;
      }
      if (latestRestored != null && !latestRestored!.isBefore(anchor)) {
        final relative =
            latestRestored!.difference(anchor).inMicroseconds /
            Duration.microsecondsPerSecond;
        elapsedSeconds = math.max(0.0, elapsedSeconds - relative);
        anchor = latestRestored!;
      }
      final remainingSeconds =
          to.difference(anchor).inMicroseconds /
              Duration.microsecondsPerSecond -
          elapsedSeconds;
      if (remainingSeconds <= _eventToleranceSeconds) break;

      final free = capacity > stored ? capacity - stored : 0.0;
      final workingTiers = <RigTier>[];
      final drainByMine = <int, double>{};
      if (free > 0) {
        for (var index = 0; index < rigs.length; index++) {
          final mineIndex = rigMineIndex[index];
          if (mineIndex < 0) continue;
          final hp = effectiveHp[mineIndex];
          if (maxHp[mineIndex] != null && (hp == null || hp <= 0)) continue;
          workingTiers.add(rigs[index].tier);
          if (maxHp[mineIndex] != null) {
            drainByMine.update(
              mineIndex,
              (value) =>
                  value +
                  content.mineDrainPerSecond(rigs[index].tier, extraction),
              ifAbsent: () =>
                  content.mineDrainPerSecond(rigs[index].tier, extraction),
            );
          }
        }
      }
      final totalRate = workingTiers.isEmpty
          ? 0.0
          : content.effectiveSiteRate(site.id, workingTiers, extraction);

      // Event order comes from physical durations; the microsecond ceiling is
      // only used for the timestamps written to the save.
      final eventLimit = remainingSeconds + _eventToleranceSeconds;
      var nextDuration = double.infinity;
      void consider(double duration) {
        // A positive HP can still divide to zero (subnormal); consuming that
        // zero-duration depletion before production guarantees progress.
        if (duration >= 0 &&
            duration <= eventLimit &&
            duration < nextDuration) {
          nextDuration = duration;
        }
      }

      for (final mine in mines) {
        final deadline = mine.refillAtUtc;
        if (deadline == null) continue;
        final deadlineSeconds =
            deadline.difference(anchor).inMicroseconds /
            Duration.microsecondsPerSecond;
        consider(deadlineSeconds - elapsedSeconds);
      }
      final depletionDurations = <int, double>{};
      for (final entry in drainByMine.entries) {
        final duration = effectiveHp[entry.key]! / entry.value;
        depletionDurations[entry.key] = duration;
        consider(duration);
      }
      double? fillDuration;
      if (totalRate > 0) {
        fillDuration = free / totalRate;
        consider(fillDuration);
      }

      final hasEvent = nextDuration.isFinite;
      final dt = hasEvent && nextDuration <= remainingSeconds
          ? nextDuration
          : remainingSeconds;
      final eventElapsed = elapsedSeconds + dt;
      final simultaneousLimit = hasEvent
          ? nextDuration + _simultaneousToleranceSeconds(nextDuration)
          : double.infinity;
      final fillEvent =
          hasEvent && fillDuration != null && fillDuration <= simultaneousLimit;
      final exhaustedMines = <int>{
        if (hasEvent)
          for (final entry in depletionDurations.entries)
            if (entry.value <= simultaneousLimit) entry.key,
      };

      if (totalRate > 0) {
        final delta = fillEvent ? free : math.min(totalRate * dt, free);
        if (delta > 0) {
          stored += delta;
          if (stored > capacity) stored = capacity;
          produced += delta;
        }
        for (final entry in drainByMine.entries) {
          final remaining = effectiveHp[entry.key]! - entry.value * dt;
          effectiveHp[entry.key] = remaining > 0 ? remaining : 0;
        }
        // HP reaching zero and the exhaustion transition are one decision, so
        // no output can carry zero HP without a deadline and history.
        for (final entry in drainByMine.entries) {
          if (effectiveHp[entry.key]! > 0 &&
              !exhaustedMines.contains(entry.key)) {
            continue;
          }
          effectiveHp[entry.key] = 0;
          mines[entry.key] = mines[entry.key].copyWith(
            refillAtUtc: _timestampAt(
              anchor,
              eventElapsed,
            ).add(MiningContentRegistry.mineRefillDuration),
            everExhausted: true,
          );
          changed = true;
        }
        if (stored >= capacity) {
          stored = capacity;
          firstFullAtUtc ??= _timestampAt(anchor, eventElapsed);
        }
        changed = true;
      }
      elapsedSeconds = eventElapsed;
    }

    if (!changed && stored == progress.storedAmount) {
      return SiteAdvanceResult(site: progress, produced: 0);
    }
    return SiteAdvanceResult(
      site: progress.copyWith(
        storedAmount: stored,
        mines: [
          for (var index = 0; index < deposits.length; index++)
            if (maxHp[index] == null)
              mines[index]
            else
              _canonicalMine(mines[index], effectiveHp[index]!, maxHp[index]!),
        ],
      ),
      produced: produced,
      firstFullAtUtc: firstFullAtUtc,
    );
  }

  AccrualResult accrue(MiningSave state, DateTime nowUtc) {
    final now = nowUtc.toUtc();
    final rawElapsed = now.difference(state.lastAccruedAtUtc);
    if (rawElapsed <= Duration.zero) {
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

    const offlineCap = MiningContentRegistry.offlineAccrualCap;
    final elapsed = rawElapsed > offlineCap ? offlineCap : rawElapsed;
    final windowStart = state.lastAccruedAtUtc;
    final windowEnd = windowStart.add(elapsed);
    final produced = <ResourceType, double>{};
    final producedByPlanet = <MiningPlanetId, Map<ResourceType, double>>{};
    final full = <MiningSiteId>{};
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
        if (rawElapsed > offlineCap) {
          final restored = _restoreDueMines(
            siteProgress.mines,
            (deadline) => !deadline.isAfter(now),
          );
          if (restored != null) {
            siteProgress = siteProgress.copyWith(mines: restored.mines);
          }
        }
        sites[definition.id] = siteProgress;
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
        final capacity = content.effectiveSiteCapacity(
          definition.id,
          deployed.map((placement) => placement.tier),
          state.technology.logistics,
        );
        if (capacity > 0 && siteProgress.storedAmount >= capacity) {
          full.add(definition.id);
        }
      }
    }

    return AccrualResult(
      state: state.copyWith(lastAccruedAtUtc: now, sites: sites),
      summary: OfflineProductionSummary(
        elapsedAway: rawElapsed,
        elapsedUsed: elapsed,
        produced: Map.unmodifiable(produced),
        productionByPlanet:
            Map.unmodifiable(<MiningPlanetId, Map<ResourceType, double>>{
              for (final entry in producedByPlanet.entries)
                entry.key: Map.unmodifiable(entry.value),
            }),
        fullSites: Set.unmodifiable(full),
        wasOfflineCapped: rawElapsed > offlineCap,
      ),
    );
  }
}

/// Returns the restored mine list and the indexes whose deadlines were
/// cleared when [isDue] matches.
({List<MineProgress> mines, List<int> restored})? _restoreDueMines(
  List<MineProgress> mines,
  bool Function(DateTime deadline) isDue,
) {
  List<MineProgress>? restoredMines;
  final restoredIndexes = <int>[];
  for (var index = 0; index < mines.length; index++) {
    final deadline = mines[index].refillAtUtc;
    if (deadline != null && isDue(deadline)) {
      restoredMines ??= List<MineProgress>.of(mines);
      restoredMines[index] = restoredMines[index].copyWith(
        remainingHp: null,
        refillAtUtc: null,
      );
      restoredIndexes.add(index);
    }
  }
  if (restoredMines == null) return null;
  return (mines: restoredMines, restored: restoredIndexes);
}

/// Microsecond ceiling of [elapsedSeconds] from [origin], with a tiny guard so
/// a mathematically integral event time is not pushed to the next microsecond
/// by accumulated floating-point addition.
DateTime _timestampAt(DateTime origin, double elapsedSeconds) => origin.add(
  Duration(
    microseconds:
        (elapsedSeconds * Duration.microsecondsPerSecond -
                _timestampToleranceMicros)
            .ceil(),
  ),
);

/// Full finite HP is canonicalized to null; partial and dry HP are stored
/// numerically so serialization never loses a partly worked mine.
MineProgress _canonicalMine(
  MineProgress mine,
  double effectiveHp,
  double maxHp,
) {
  assert(
    effectiveHp > 0 || (mine.refillAtUtc != null && mine.everExhausted),
    'zero HP must carry a refill deadline and exhaustion history',
  );
  return effectiveHp >= maxHp
      ? MineProgress(
          refillAtUtc: mine.refillAtUtc,
          everExhausted: mine.everExhausted,
        )
      : mine.copyWith(remainingHp: effectiveHp);
}
