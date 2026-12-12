import 'package:horologium/mining/mining_content.dart';

/// Finite-HP content for persistence and controller tests, in each planet's
/// damage unit. Landing Basin's first three pockets have 100, 50 and 25 HP;
/// pockets 3-5 stay unlimited and every seam/lode gets production-scale
/// values so a commissioned site can carry legal exhaustion history. Carbon
/// Ridge's first
/// pocket has 100 HP and Frozen Basin's first pocket has 800 (an 8 s T1 clear
/// at Lunar's 100 damage/s). Supplying this map replaces the authored table,
/// so every other mine stays unlimited.
final MiningContentRegistry finiteMineContent =
    MiningContentRegistry.stellarMining(
      maxMineHp: const {
        MiningSiteId.landingBasin: {
          0: 100,
          1: 50,
          2: 25,
          6: 2700,
          7: 2700,
          8: 2700,
          9: 2700,
          10: 9600,
          11: 9600,
          12: 9600,
        },
        MiningSiteId.carbonRidge: {0: 100},
        MiningSiteId.frozenBasin: {0: 800},
      },
    );

/// Deterministic event times for the accrual kernel matrix. A T1 rig drains
/// 10 HP/s at Extraction 0, so Landing Basin's first pocket dries in 2 s
/// (20 HP), the second in 0.5 s (5 HP), the third in 0.25 s (2.5 HP,
/// fractional), and the first seam in 10 s with two T1 rigs (200 HP).
/// Pockets 3-5 and every other authored mine stay unlimited.
final MiningContentRegistry eventMineContent =
    MiningContentRegistry.stellarMining(
      maxMineHp: const {
        MiningSiteId.landingBasin: {0: 20, 1: 5, 2: 2.5, 6: 200},
      },
    );
