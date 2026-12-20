import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';

void main() {
  final content = MiningContentRegistry.stellarMining();
  final now = DateTime.utc(2026, 8, 26, 12);

  MiningSave unlockedState(Set<MiningSiteId> unlocked) {
    final base = MiningSave.initial(nowUtc: now);
    return base.copyWith(
      sites: {
        ...base.sites,
        for (final site in MiningSiteId.values)
          site: base.sites[site]!.copyWith(unlocked: unlocked.contains(site)),
      },
    );
  }

  test('initial save discovers only its unlocked starter site', () {
    final state = MiningSave.initial(nowUtc: now);

    expect(discoveredResources(content, state.sites), [ResourceType.gold]);
  });

  test('lists resources of unlocked sites in authored site order', () {
    final state = unlockedState({
      MiningSiteId.landingBasin,
      MiningSiteId.carbonRidge,
      MiningSiteId.graniteCrater,
    });

    expect(discoveredResources(content, state.sites), [
      ResourceType.gold,
      ResourceType.coal,
      ResourceType.stone,
    ]);
  });

  test('includes unlocked sites across planets and skips locked sites', () {
    final state = unlockedState({
      MiningSiteId.heliumMare,
      MiningSiteId.ochreBasin,
      MiningSiteId.landingBasin,
    });

    expect(discoveredResources(content, state.sites), [
      ResourceType.gold,
      ResourceType.helium3,
      ResourceType.ironOre,
    ]);
  });
}
