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

/// Physical-time tolerance for window inclusion and refill arrival. One
/// microsecond has 1e6 nanoseconds; this is 1e-12 s.
const double _eventToleranceMicros = 1e-6;

/// Sub-microsecond timeline remainder below this is treated as an exact
/// microsecond boundary. One nanosecond is far below the one-microsecond
/// timestamps the save stores.
const double _fractionToleranceMicros = 1e-3;

/// Grouping tolerance for physically simultaneous continuous events (fill and
/// depletion) in microseconds. Long partitioned runs accumulate rounding in
/// cargo and HP separately, so this scales with the event time while staying
/// far below the 0.5 us distinction the ordered event tests require.
double _simultaneousToleranceMicros(double durationMicros) =>
    1e-2 + 1e-12 * durationMicros;

/// Persisted cargo and HP are quantized to this decimal unit so partitioned
/// updates of decimal-authored rates do not accumulate binary representation
/// bias. Above [_maxQuantizedMagnitude] a double's own precision is finer than
/// this grid, so the value is left untouched.
const double _stateQuantum = 1e-9;
const double _maxQuantizedMagnitude = 9e6;

double _quantizeState(double value) {
  if (!value.isFinite || value.abs() > _maxQuantizedMagnitude) return value;
  return (value * 1e9).roundToDouble() / 1e9;
}

double _quantizeHp(double value) {
  if (value <= 0) return 0;
  final quantized = _quantizeState(value);
  return quantized <= 0 ? _stateQuantum : quantized;
}

double _quantizeStored(double value, double capacity) {
  if (value >= capacity) return capacity;
  if (value <= 0) return 0;
  final quantized = _quantizeState(value);
  return quantized >= capacity ? capacity : quantized;
}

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
    final windowMicros = to.difference(from).inMicroseconds;
    var stored = _quantizeState(progress.storedAmount);
    final startStored = stored;
    DateTime? firstFullAtUtc;
    // The timeline is an exact integer-microsecond cursor plus a sub-microsecond
    // remainder. All boundary comparisons subtract from an integer, so no
    // large seconds-to-microseconds conversion can push a timestamp past its
    // own window or projection horizon.
    var elapsedMicros = 0;
    var fractionMicros = 0.0;
    var changed = false;

    DateTime timestampNow() => from.add(
      Duration(
        microseconds:
            elapsedMicros + (fractionMicros > _fractionToleranceMicros ? 1 : 0),
      ),
    );

    void advanceTimeline(double deltaMicros) {
      final whole = deltaMicros.floor();
      final nextFraction = fractionMicros + (deltaMicros - whole);
      if (nextFraction >= 1 - _fractionToleranceMicros) {
        elapsedMicros += whole + 1;
        fractionMicros = 0;
      } else if (nextFraction <= _fractionToleranceMicros) {
        elapsedMicros += whole;
        fractionMicros = 0;
      } else {
        elapsedMicros += whole;
        fractionMicros = nextFraction;
      }
    }

    while (true) {
      // Resolve every refill whose exact microsecond deadline has arrived, and
      // update effective HP only for those restored indexes. Other finite mines
      // keep their working HP and their future deadlines.
      final restored = _restoreDueMines(
        mines,
        (deadline) =>
            deadline.difference(from).inMicroseconds -
                elapsedMicros -
                fractionMicros <=
            _eventToleranceMicros,
      );
      if (restored != null) {
        mines = restored.mines;
        for (final index in restored.restored) {
          final authored = maxHp[index];
          if (authored != null) effectiveHp[index] = authored;
        }
        changed = true;
      }
      final remainingMicros = windowMicros - elapsedMicros - fractionMicros;
      if (remainingMicros <= _eventToleranceMicros) break;

      // A positive HP below one persisted quantum depletes before any
      // representable production. Consume it now, so a separate fill boundary
      // cannot credit cargo at the same zero elapsed time.
      var exhaustedBeforeProduction = false;
      for (var index = 0; index < deposits.length; index++) {
        final authored = maxHp[index];
        final hp = effectiveHp[index];
        if (authored == null || hp == null || hp <= 0) continue;
        if (hp >= _stateQuantum) continue;
        effectiveHp[index] = 0;
        mines[index] = mines[index].copyWith(
          refillAtUtc: timestampNow().add(
            MiningContentRegistry.mineRefillDuration,
          ),
          everExhausted: true,
        );
        changed = true;
        exhaustedBeforeProduction = true;
      }
      if (exhaustedBeforeProduction) continue;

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

      final eventLimitMicros = remainingMicros + _eventToleranceMicros;
      var nextDurationMicros = double.infinity;
      var earliestRefillMicros = double.infinity;
      void consider(double durationMicros) {
        if (durationMicros > 0 &&
            durationMicros <= eventLimitMicros &&
            durationMicros < nextDurationMicros) {
          nextDurationMicros = durationMicros;
        }
      }

      for (final mine in mines) {
        final deadline = mine.refillAtUtc;
        if (deadline == null) continue;
        final durationMicros =
            deadline.difference(from).inMicroseconds -
            elapsedMicros -
            fractionMicros;
        if (durationMicros > 0 && durationMicros < earliestRefillMicros) {
          earliestRefillMicros = durationMicros;
        }
        consider(durationMicros);
      }
      final depletionDurations = <int, double>{};
      for (final entry in drainByMine.entries) {
        final durationMicros =
            effectiveHp[entry.key]! /
            entry.value *
            Duration.microsecondsPerSecond;
        depletionDurations[entry.key] = durationMicros;
        consider(durationMicros);
      }
      double? fillDurationMicros;
      if (totalRate > 0) {
        fillDurationMicros = free / totalRate * Duration.microsecondsPerSecond;
        consider(fillDurationMicros);
      }

      final hasEvent = nextDurationMicros.isFinite;
      final dtMicros = hasEvent
          ? math.min(nextDurationMicros, remainingMicros)
          : remainingMicros;
      // A refill or the window end is a hard boundary: simultaneous grouping
      // must not pull a fill (or a later depletion) across it.
      final hardLimitMicros = math.min(remainingMicros, earliestRefillMicros);
      final simultaneousLimitMicros = hasEvent
          ? math.min(
              nextDurationMicros +
                  _simultaneousToleranceMicros(nextDurationMicros),
              hardLimitMicros + _eventToleranceMicros,
            )
          : double.infinity;
      final fillEvent =
          hasEvent &&
          fillDurationMicros != null &&
          fillDurationMicros <= simultaneousLimitMicros;
      final exhaustedMines = <int>{
        if (hasEvent)
          for (final entry in depletionDurations.entries)
            if (entry.value <= simultaneousLimitMicros) entry.key,
      };

      advanceTimeline(dtMicros);
      final eventTimestamp = timestampNow();
      final dtSeconds = dtMicros / Duration.microsecondsPerSecond;
      if (totalRate > 0) {
        final delta = fillEvent ? free : math.min(totalRate * dtSeconds, free);
        if (delta > 0) {
          stored = _quantizeStored(stored + delta, capacity);
        }
        for (final entry in drainByMine.entries) {
          effectiveHp[entry.key] = _quantizeHp(
            effectiveHp[entry.key]! - entry.value * dtSeconds,
          );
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
            refillAtUtc: eventTimestamp.add(
              MiningContentRegistry.mineRefillDuration,
            ),
            everExhausted: true,
          );
          changed = true;
        }
        if (stored >= capacity) {
          stored = capacity;
          firstFullAtUtc ??= eventTimestamp;
        }
        changed = true;
      }
    }

    if (!changed && stored == progress.storedAmount) {
      return SiteAdvanceResult(site: progress, produced: 0);
    }
    final produced = stored > startStored ? stored - startStored : 0.0;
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
