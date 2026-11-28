import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_grid.dart';

void main() {
  const target = MiningDepositDefinition(
    x: 3,
    y: 3,
    size: 1,
    requiredSurveyingLevel: 0,
  );
  const deposits = [target];

  MiningPlacementResult placement(
    MiningGridCell candidate, {
    Iterable<MiningGridCell> occupied = const [],
    int surveying = 5,
    List<MiningDepositDefinition> authored = deposits,
  }) => evaluateMiningPlacement(
    gridWidth: 8,
    gridHeight: 8,
    deposits: authored,
    occupiedRigCells: occupied,
    candidate: candidate,
    surveyingLevel: surveying,
    maxRigCount: 4,
  );

  test('deposit footprints and orthogonal adjacency are exact', () {
    expect(target.contains(const MiningGridCell(3, 3)), isTrue);
    expect(target.isOrthogonallyAdjacent(const MiningGridCell(3, 2)), isTrue);
    expect(target.isOrthogonallyAdjacent(const MiningGridCell(2, 2)), isFalse);
  });

  test('deposit capacity is its authored width, not its perimeter length', () {
    for (final size in [1, 2, 3, 4]) {
      final deposit = MiningDepositDefinition(
        x: 2,
        y: 2,
        size: size,
        requiredSurveyingLevel: 0,
      );
      final perimeter = miningPerimeterCells(
        gridWidth: 8,
        gridHeight: 8,
        deposits: [deposit],
        target: deposit,
      );
      expect(deposit.capacity, size);
      expect(perimeter.length, greaterThan(deposit.capacity));
    }
  });

  test('a deposit admits at most its width in rigs', () {
    for (final size in [1, 2, 3, 4]) {
      final deposit = MiningDepositDefinition(
        x: 2,
        y: 2,
        size: size,
        requiredSurveyingLevel: 0,
      );
      final cells = miningPerimeterCells(
        gridWidth: 8,
        gridHeight: 8,
        deposits: [deposit],
        target: deposit,
      ).toList();
      MiningPlacementResult place(int index) => evaluateMiningPlacement(
        gridWidth: 8,
        gridHeight: 8,
        deposits: [deposit],
        occupiedRigCells: cells.take(index),
        candidate: cells[index],
        surveyingLevel: 0,
        maxRigCount: 10,
      );

      for (var index = 0; index < size; index++) {
        expect(
          place(index).isAllowed,
          isTrue,
          reason: 'size $size place $index',
        );
      }
      final overflow = place(size);
      expect(
        overflow.rejection,
        MiningPlacementRejection.mineAtCapacity,
        reason: 'size $size',
      );
      expect(overflow.target, deposit);
    }
  });

  test('Surveying rejection precedes the deposit capacity rejection', () {
    const locked = MiningDepositDefinition(
      x: 3,
      y: 3,
      size: 1,
      requiredSurveyingLevel: 3,
    );
    final cells = miningPerimeterCells(
      gridWidth: 8,
      gridHeight: 8,
      deposits: const [locked],
      target: locked,
    ).toList();

    final result = evaluateMiningPlacement(
      gridWidth: 8,
      gridHeight: 8,
      deposits: const [locked],
      occupiedRigCells: [cells.first],
      candidate: cells[1],
      surveyingLevel: 0,
      maxRigCount: 10,
    );

    expect(result.rejection, MiningPlacementRejection.surveyingLocked);
  });

  test('another deposit remains legal after the first caps', () {
    const first = MiningDepositDefinition(
      x: 1,
      y: 1,
      size: 1,
      requiredSurveyingLevel: 0,
    );
    const second = MiningDepositDefinition(
      x: 5,
      y: 1,
      size: 1,
      requiredSurveyingLevel: 0,
    );
    const firstCell = MiningGridCell(1, 0);
    const secondCell = MiningGridCell(5, 0);

    expect(
      placement(firstCell, authored: const [first, second]).isAllowed,
      true,
    );
    expect(
      placement(
        secondCell,
        authored: const [first, second],
        occupied: const [firstCell],
      ).isAllowed,
      isTrue,
    );
    expect(
      placement(
        const MiningGridCell(2, 1),
        authored: const [first, second],
        occupied: const [firstCell],
      ).rejection,
      MiningPlacementRejection.mineAtCapacity,
    );
  });

  test('a one-cell resource caps at one rig on its perimeter', () {
    expect(
      miningPerimeterCells(
        gridWidth: 8,
        gridHeight: 8,
        deposits: deposits,
        target: target,
      ),
      {
        const MiningGridCell(3, 2),
        const MiningGridCell(2, 3),
        const MiningGridCell(4, 3),
        const MiningGridCell(3, 4),
      },
    );

    final second = evaluateMiningPlacement(
      gridWidth: 8,
      gridHeight: 8,
      deposits: deposits,
      occupiedRigCells: const [MiningGridCell(3, 2)],
      candidate: const MiningGridCell(2, 3),
      surveyingLevel: 0,
      maxRigCount: 4,
    );
    expect(second.isAllowed, isFalse);
    expect(second.rejection, MiningPlacementRejection.mineAtCapacity);
    expect(second.target, target);
  });

  test('placement returns the unique target', () {
    final result = placement(const MiningGridCell(3, 2), surveying: 0);
    expect(result.isAllowed, isTrue);
    expect(result.target, target);
  });

  test('placement rejection matrix is exact', () {
    expect(
      placement(
        const MiningGridCell(3, 2),
        occupied: const [
          MiningGridCell(1, 1),
          MiningGridCell(2, 1),
          MiningGridCell(3, 1),
          MiningGridCell(4, 1),
        ],
      ).rejection,
      MiningPlacementRejection.siteAtCapacity,
    );
    expect(
      placement(const MiningGridCell(-1, 0)).rejection,
      MiningPlacementRejection.outsideGrid,
    );
    final depositCell = placement(const MiningGridCell(3, 3), surveying: 0);
    expect(depositCell.rejection, MiningPlacementRejection.depositCell);
    expect(depositCell.target, target);
    expect(
      placement(
        const MiningGridCell(3, 2),
        occupied: const [MiningGridCell(3, 2)],
      ).rejection,
      MiningPlacementRejection.rigOccupied,
    );
    expect(
      placement(const MiningGridCell(0, 0)).rejection,
      MiningPlacementRejection.noAdjacentDeposit,
    );
    const ambiguous = [
      MiningDepositDefinition(x: 3, y: 3, size: 1, requiredSurveyingLevel: 0),
      MiningDepositDefinition(x: 3, y: 1, size: 1, requiredSurveyingLevel: 0),
    ];
    expect(
      placement(const MiningGridCell(3, 2), authored: ambiguous).rejection,
      MiningPlacementRejection.ambiguousAdjacentDeposit,
    );
    const locked = MiningDepositDefinition(
      x: 3,
      y: 3,
      size: 1,
      requiredSurveyingLevel: 3,
    );
    expect(
      placement(
        const MiningGridCell(3, 2),
        surveying: 0,
        authored: [locked],
      ).rejection,
      MiningPlacementRejection.surveyingLocked,
    );
  });

  test('placement rejection messages are shared and exhaustive', () {
    const ambiguous = [
      MiningDepositDefinition(x: 3, y: 3, size: 1, requiredSurveyingLevel: 0),
      MiningDepositDefinition(x: 3, y: 1, size: 1, requiredSurveyingLevel: 0),
    ];
    const locked = MiningDepositDefinition(
      x: 3,
      y: 3,
      size: 1,
      requiredSurveyingLevel: 3,
    );
    final cases = <MiningPlacementResult, String>{
      placement(
        const MiningGridCell(3, 2),
        occupied: const [
          MiningGridCell(1, 1),
          MiningGridCell(2, 1),
          MiningGridCell(3, 1),
          MiningGridCell(4, 1),
        ],
      ): 'This site already has its maximum rigs.',
      placement(const MiningGridCell(-1, 0)): 'Choose a valid grid cell.',
      placement(const MiningGridCell(3, 3)): 'Resources occupy this cell.',
      placement(
        const MiningGridCell(3, 2),
        occupied: const [MiningGridCell(3, 2)],
      ): 'Grid cell is already occupied.',
      placement(const MiningGridCell(0, 0)):
          'Place the rig next to a resource.',
      placement(const MiningGridCell(3, 2), authored: ambiguous):
          'Place the rig next to a single resource.',
      placement(const MiningGridCell(3, 2), surveying: 0, authored: [locked]):
          'Requires Surveying 3.',
      placement(
        const MiningGridCell(2, 1),
        authored: const [
          MiningDepositDefinition(
            x: 1,
            y: 1,
            size: 1,
            requiredSurveyingLevel: 0,
          ),
        ],
        occupied: const [MiningGridCell(1, 0)],
      ): 'This resource already has its maximum rigs.',
    };

    expect({
      for (final entry in cases.entries) entry.key.rejection,
    }, MiningPlacementRejection.values.toSet());
    for (final entry in cases.entries) {
      expect(
        miningPlacementRejectionMessage(entry.key),
        entry.value,
        reason: '${entry.key.rejection}',
      );
    }
  });
}
