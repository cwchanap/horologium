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

/// Events within one microsecond of the window end count as at the end, so a
/// boundary that floating-point division places a hair past the end still
/// drains/fills on the final microsecond.
const double _eventToleranceMicros = 1;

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
    var stored = progress.storedAmount;
    var produced = 0.0;
    DateTime? firstFullAtUtc;
    var cursor = from;
    var cursorMicros = 0;
    var changed = false;

    while (true) {
      final restored = _restoreDueMines(mines, cursor);
      if (restored != null) {
        mines = restored;
        for (var index = 0; index < deposits.length; index++) {
          if (maxHp[index] != null) {
            effectiveHp[index] = maxHp[index];
          }
        }
        changed = true;
      }
      if (cursorMicros >= windowMicros) break;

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
      final remainingMicros = windowMicros - cursorMicros;
      var nextOffsetMicros = remainingMicros;
      for (final mine in mines) {
        final deadline = mine.refillAtUtc;
        if (deadline == null) continue;
        final offset = deadline.difference(cursor).inMicroseconds;
        if (offset > 0 && offset < nextOffsetMicros) {
          nextOffsetMicros = offset;
        }
      }
      final depletionMicros = <int, int>{};
      for (final entry in drainByMine.entries) {
        final offset = _eventOffsetMicros(
          effectiveHp[entry.key]! / entry.value,
          remainingMicros,
        );
        if (offset == null) continue;
        depletionMicros[entry.key] = offset;
        if (offset < nextOffsetMicros) nextOffsetMicros = offset;
      }
      int? fillMicros;
      if (totalRate > 0) {
        fillMicros = _eventOffsetMicros(free / totalRate, remainingMicros);
        if (fillMicros != null && fillMicros < nextOffsetMicros) {
          nextOffsetMicros = fillMicros;
        }
      }

      cursor = cursor.add(Duration(microseconds: nextOffsetMicros));
      cursorMicros += nextOffsetMicros;
      final dtSeconds = nextOffsetMicros / Duration.microsecondsPerSecond;
      if (totalRate > 0) {
        final delta = fillMicros == nextOffsetMicros
            ? free
            : math.min(totalRate * dtSeconds, free);
        if (delta > 0) {
          stored += delta;
          if (stored > capacity) stored = capacity;
          produced += delta;
          changed = true;
        }
        for (final entry in drainByMine.entries) {
          final remaining = effectiveHp[entry.key]! - entry.value * dtSeconds;
          effectiveHp[entry.key] = remaining > 0 ? remaining : 0;
        }
      }
      if (fillMicros == nextOffsetMicros) {
        stored = capacity;
        firstFullAtUtc ??= cursor;
        changed = true;
      }
      for (final entry in depletionMicros.entries) {
        if (entry.value != nextOffsetMicros) continue;
        effectiveHp[entry.key] = 0;
        mines[entry.key] = mines[entry.key].copyWith(
          refillAtUtc: cursor.add(MiningContentRegistry.mineRefillDuration),
          everExhausted: true,
        );
        changed = true;
      }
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
          final restored = _restoreDueMines(siteProgress.mines, now);
          if (restored != null) {
            siteProgress = siteProgress.copyWith(mines: restored);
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

/// Converts a positive duration in seconds to a microsecond offset no later
/// than [limitMicros], or null when the event falls clearly past the window.
int? _eventOffsetMicros(double seconds, int limitMicros) {
  final micros = seconds * Duration.microsecondsPerSecond;
  if (micros.isNaN || micros < 0) return null;
  if (micros > limitMicros + _eventToleranceMicros) return null;
  final offset = micros.ceil();
  return offset > limitMicros ? limitMicros : offset;
}

/// Returns a restored mine list when any refill deadline is due at [atUtc].
List<MineProgress>? _restoreDueMines(List<MineProgress> mines, DateTime atUtc) {
  List<MineProgress>? restored;
  for (var index = 0; index < mines.length; index++) {
    final deadline = mines[index].refillAtUtc;
    if (deadline != null && !deadline.isAfter(atUtc)) {
      restored ??= List<MineProgress>.of(mines);
      restored[index] = restored[index].copyWith(
        remainingHp: null,
        refillAtUtc: null,
      );
    }
  }
  return restored;
}

/// Full finite HP is canonicalized to null; partial and dry HP are stored
/// numerically so serialization never loses a partly worked mine.
MineProgress _canonicalMine(
  MineProgress mine,
  double effectiveHp,
  double maxHp,
) => effectiveHp >= maxHp
    ? MineProgress(
        refillAtUtc: mine.refillAtUtc,
        everExhausted: mine.everExhausted,
      )
    : mine.copyWith(remainingHp: effectiveHp);
