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

/// Deterministic event times for the accrual kernel matrix. A T1 rig drains
/// 10 HP/s at Extraction 0, so Landing Basin's first pocket dries in 2 s
/// (20 HP), the second in 0.5 s (5 HP), the third in 0.25 s (2.5 HP,
/// fractional), and the first seam in 10 s with two T1 rigs (200 HP).
/// The fourth pocket and every other authored mine stay unlimited.
final MiningContentRegistry eventMineContent =
    MiningContentRegistry.stellarMining(
      maxMineHp: const {
        MiningSiteId.landingBasin: {0: 20, 1: 5, 2: 2.5, 4: 200},
      },
    );
