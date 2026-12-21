import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_mining_layout.dart';

import 'mining_grid_fixtures.dart';

void main() {
  test('openMotherlodeHistory marks the first two deposits of every finite '
      'band on production content', () {
    final content = MiningContentRegistry.stellarMining();
    for (final site in content.planets.values.expand(
      (planet) => planet.sites,
    )) {
      final mines = openMotherlodeHistory(site);
      expect(mines, hasLength(MiningContentRegistry.minesPerSite));
      final exhausted = <int>{
        for (var index = 0; index < mines.length; index++)
          if (mines[index].everExhausted) index,
      };
      // Order is authoritative: the exhaustion flags land on the two lowest
      // indices of each finite band, one full ordered list per site.
      expect(exhausted, const {0, 1, 6, 7, 10, 11}, reason: site.name);
      for (final index in exhausted) {
        expect(
          mines[index].remainingHp,
          isNull,
          reason: '${site.name} #$index',
        );
        expect(
          mines[index].refillAtUtc,
          isNull,
          reason: '${site.name} #$index',
        );
      }
      // The Motherlode (index 13) and all other mines stay pristine.
      expect(mines[13], const MineProgress(), reason: site.name);
      expect(
        SiteMiningLayout.openBandsOf(
          site: site,
          progress: SiteProgress(
            stage: MiningSiteStage.built,
            commissioned: false,
            storedAmount: 0,
            rigPlacements: const [],
            mines: mines,
          ),
        ),
        4,
        reason: site.name,
      );
    }
  });
}
