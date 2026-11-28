import 'package:horologium/mining/mining_content.dart';

/// Finite-HP content for persistence and controller tests. Landing Basin's
/// first three pockets have 100, 50 and 25 HP; Carbon Ridge's first pocket and
/// Frozen Basin's first pocket have 100 and 80. Every other authored mine
/// remains unlimited.
final MiningContentRegistry finiteMineContent =
    MiningContentRegistry.stellarMining(
      maxMineHp: const {
        MiningSiteId.landingBasin: {0: 100, 1: 50, 2: 25},
        MiningSiteId.carbonRidge: {0: 100},
        MiningSiteId.frozenBasin: {0: 80},
      },
    );
