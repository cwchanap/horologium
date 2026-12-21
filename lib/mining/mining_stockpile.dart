import 'package:flutter/foundation.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_deck_view.dart';

final _maxStock = BigInt.from(
  kIsWeb ? 0x1fffffffffffff : int.parse('9223372036854775807'),
);

/// The resources of unlocked sites, deduplicated, in first-seen authored site
/// order.
List<ResourceType> discoveredResources(
  MiningContentRegistry content,
  Map<MiningSiteId, SiteProgress> sites,
) {
  final discovered = <ResourceType>[];
  final seen = <ResourceType>{};
  for (final planet in content.planets.values) {
    for (final site in planet.sites) {
      if ((sites[site.id]?.unlocked ?? false) && seen.add(site.resource)) {
        discovered.add(site.resource);
      }
    }
  }
  return List<ResourceType>.unmodifiable(discovered);
}

List<ResourceType> _authoredResourceOrder(MiningContentRegistry content) {
  final resources = <ResourceType>[];
  final seen = <ResourceType>{};
  for (final planet in content.planets.values) {
    for (final site in planet.sites) {
      if (seen.add(site.resource)) resources.add(site.resource);
    }
  }
  return resources;
}

/// The pure result of one Sell tap: what the player is paid, the stock left
/// behind, the units this tap keeps and sells from stock, and the total units
/// sold per resource.
class MiningSalePlan {
  const MiningSalePlan._({
    required this.exactRevenue,
    required this.stockAfter,
    required this.kept,
    required this.soldFromStock,
    required this.sold,
    required this.isEmpty,
    required this.hasUnrepresentableStock,
  });

  /// Computes the tap for [state] under the design's sale rule:
  ///
  /// - `K = keep == null ? floor(S + C) : min(keep, floor(S + C))`.
  /// - Kept units come from stock first, then cargo in planet and site order.
  /// - Cargo sold is valued per site and floored once per unlocked planet.
  /// - Excess stock sold is one more floored total across all resources.
  factory MiningSalePlan.of(MiningContentRegistry content, MiningSave state) {
    final resources = _authoredResourceOrder(content);
    final sites =
        <MiningSiteId, ({ResourceType resource, MiningAmount cargo})>{};
    final cargoByResource = <ResourceType, MiningAmount>{};
    var hasCargo = false;
    for (final planetId in MiningPlanetId.values) {
      if (!state.unlockedPlanetIds.contains(planetId)) continue;
      for (final definition in content.planet(planetId).sites) {
        final cargo = state.sites[definition.id]!.exactStoredAmount;
        sites[definition.id] = (resource: definition.resource, cargo: cargo);
        if (cargo.isPositive) {
          hasCargo = true;
          cargoByResource.update(
            definition.resource,
            (total) => total + cargo,
            ifAbsent: () => cargo,
          );
        }
      }
    }

    final stockAfter = <ResourceType, int>{...state.stock};
    final kept = <ResourceType, int>{};
    final soldFromStock = <ResourceType, int>{};
    final cargoKeptUnits = <ResourceType, int>{};
    var hasUnrepresentableStock = false;
    for (final resource in resources) {
      final stock = state.stock[resource]!;
      final cargo = cargoByResource[resource] ?? MiningAmount.zero;
      final availableExact = (MiningAmount.integer(stock) + cargo)
          .floorBigInt();
      final threshold = state.keep[resource];
      final thresholdExact = threshold == null ? null : BigInt.from(threshold);
      final afterExact = thresholdExact == null
          ? availableExact
          : (thresholdExact < availableExact ? thresholdExact : availableExact);
      if (afterExact > _maxStock) {
        hasUnrepresentableStock = true;
      }
      final after = afterExact.toInt();
      stockAfter[resource] = after;
      final stockExact = BigInt.from(stock);
      final heldFromStockExact = stockExact < afterExact
          ? stockExact
          : afterExact;
      final fromCargo = (afterExact - heldFromStockExact).toInt();
      final excess = (stockExact - heldFromStockExact).toInt();
      if (fromCargo > 0) {
        kept[resource] = fromCargo;
        cargoKeptUnits[resource] = fromCargo;
      }
      if (excess > 0) soldFromStock[resource] = excess;
    }

    final takenBySite = <MiningSiteId, MiningAmount>{
      for (final id in sites.keys) id: MiningAmount.zero,
    };
    for (final resource in resources) {
      final remaining = cargoKeptUnits[resource];
      if (remaining == null) continue;
      var need = MiningAmount.integer(remaining);
      for (final planetId in MiningPlanetId.values) {
        if (!state.unlockedPlanetIds.contains(planetId)) continue;
        for (final definition in content.planet(planetId).sites) {
          if (definition.resource != resource) continue;
          final cargo = sites[definition.id]!.cargo;
          if (!cargo.isPositive) continue;
          final take = cargo < need ? cargo : need;
          takenBySite[definition.id] = take;
          need = need - take;
          if (!need.isPositive) break;
        }
        if (!need.isPositive) break;
      }
    }

    var exactRevenue = BigInt.zero;
    final soldCargoByResource = <ResourceType, MiningAmount>{};
    for (final planetId in MiningPlanetId.values) {
      if (!state.unlockedPlanetIds.contains(planetId)) continue;
      var planetValue = MiningAmount.zero;
      for (final definition in content.planet(planetId).sites) {
        final site = sites[definition.id]!;
        final soldCargo = site.cargo - takenBySite[definition.id]!;
        planetValue += content.cargoValue(
          definition.id,
          soldCargo,
          state.relaunchCount,
        );
        if (soldCargo.isPositive) {
          soldCargoByResource.update(
            site.resource,
            (total) => total + soldCargo,
            ifAbsent: () => soldCargo,
          );
        }
      }
      exactRevenue += planetValue.floorBigInt();
    }

    var stockValue = MiningAmount.zero;
    for (final resource in resources) {
      final excess = soldFromStock[resource];
      if (excess == null) continue;
      stockValue += MiningContentRegistry.resourceValue(
        resource,
        MiningAmount.integer(excess),
        state.relaunchCount,
      );
    }
    exactRevenue += stockValue.floorBigInt();

    final sold = <ResourceType, double>{};
    for (final resource in resources) {
      final excess = soldFromStock[resource] ?? 0;
      final cargoSold = soldCargoByResource[resource] ?? MiningAmount.zero;
      final total = cargoSold + MiningAmount.integer(excess);
      if (total.isPositive) sold[resource] = total.toDouble();
    }

    return MiningSalePlan._(
      exactRevenue: exactRevenue,
      stockAfter: Map<ResourceType, int>.unmodifiable(stockAfter),
      kept: Map<ResourceType, int>.unmodifiable(kept),
      soldFromStock: Map<ResourceType, int>.unmodifiable(soldFromStock),
      sold: Map<ResourceType, double>.unmodifiable(sold),
      isEmpty: !hasCargo && soldFromStock.isEmpty,
      hasUnrepresentableStock: hasUnrepresentableStock,
    );
  }

  /// Exact cash paid by this tap before platform integer narrowing:
  /// per-unlocked-planet cargo floors plus the one stock floor.
  final BigInt exactRevenue;

  /// Cash paid by this tap, narrowed to the platform integer type.
  int get revenue => exactRevenue.toInt();

  /// Complete stock after the tap for every [ResourceType]. It starts from
  /// the saved stock and overwrites authored resources in authored order.
  final Map<ResourceType, int> stockAfter;

  /// Units this tap moves from cargo into the stock, only where above 0, in
  /// authored order.
  final Map<ResourceType, int> kept;

  /// Excess stock sold by this tap, only where above 0, in authored order.
  final Map<ResourceType, int> soldFromStock;

  /// Total units sold this tap (cargo plus excess stock), only where above 0.
  final Map<ResourceType, double> sold;

  /// True when no unlocked site has cargo and no stock exceeds its threshold.
  final bool isEmpty;

  /// True when the threshold rule would keep more units than the platform
  /// integer type can represent.
  final bool hasUnrepresentableStock;
}

/// One discovered resource row on the Stockpile sheet.
class StockpileRowView {
  const StockpileRowView({
    required this.resource,
    required this.name,
    required this.held,
    required this.keep,
    required this.unitPrice,
    required this.barFraction,
  });

  final ResourceType resource;
  final String name;
  final int held;

  /// The keep threshold; null means ALL.
  final int? keep;

  /// Exact sale value of one unit under the current relaunch multiplier.
  final double unitPrice;

  /// Held divided by the keep threshold, clamped to 0..1: full for a held
  /// ALL threshold, empty when nothing is held or keep is 0.
  final double barFraction;
}

/// Presentation projection for the Stockpile sheet: the Sell affordance, one
/// row per discovered resource and the undiscovered resource count.
class StockpileSheetView {
  const StockpileSheetView({
    required this.sale,
    required this.rows,
    required this.undiscoveredCount,
    this.isBusy = false,
  });

  factory StockpileSheetView.from({
    required MiningSave state,
    required MiningContentRegistry content,
    bool isBusy = false,
  }) {
    final resources = discoveredResources(content, state.sites);
    return StockpileSheetView(
      sale: MiningSaleAffordance.from(
        isBusy: isBusy,
        plan: MiningSalePlan.of(content, state),
      ),
      rows: List<StockpileRowView>.unmodifiable([
        for (final resource in resources)
          StockpileRowView(
            resource: resource,
            name: MiningContentRegistry.resourceSilhouettes[resource]!.name,
            held: state.stock[resource]!,
            keep: state.keep[resource],
            unitPrice: MiningContentRegistry.resourceValue(
              resource,
              MiningAmount.integer(1),
              state.relaunchCount,
            ).toDouble(),
            barFraction: _barFraction(
              held: state.stock[resource]!,
              keep: state.keep[resource],
            ),
          ),
      ]),
      undiscoveredCount: ResourceType.values.length - resources.length,
      isBusy: isBusy,
    );
  }

  final MiningSaleAffordance sale;
  final List<StockpileRowView> rows;
  final int undiscoveredCount;
  final bool isBusy;

  static double _barFraction({required int held, required int? keep}) {
    if (held <= 0) return 0;
    if (keep == null) return 1;
    if (keep <= 0) return 0;
    final fraction = held / keep;
    return fraction >= 1 ? 1 : fraction;
  }
}
