enum MiningPlacementRejection {
  siteAtCapacity,
  outsideGrid,
  depositCell,
  rigOccupied,
  noAdjacentDeposit,
  ambiguousAdjacentDeposit,
  bandLocked,
  mineAtCapacity,
}

class MiningGridCell {
  const MiningGridCell(this.x, this.y);
  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is MiningGridCell && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => '($x,$y)';
}

class MiningDepositDefinition {
  const MiningDepositDefinition({
    required this.x,
    required this.y,
    required this.size,
  });

  final int x;
  final int y;
  final int size;

  /// Rigs this deposit can host, one per authored width unit.
  int get capacity => size;

  bool contains(MiningGridCell cell) =>
      cell.x >= x && cell.x < x + size && cell.y >= y && cell.y < y + size;

  bool isOrthogonallyAdjacent(MiningGridCell cell) {
    final inColumns = cell.x >= x && cell.x < x + size;
    final inRows = cell.y >= y && cell.y < y + size;
    return (inColumns && (cell.y == y - 1 || cell.y == y + size)) ||
        (inRows && (cell.x == x - 1 || cell.x == x + size));
  }

  @override
  bool operator ==(Object other) =>
      other is MiningDepositDefinition &&
      other.x == x &&
      other.y == y &&
      other.size == size;

  @override
  int get hashCode => Object.hash(x, y, size);
}

class MiningPlacementResult {
  const MiningPlacementResult.allowed(this.target) : rejection = null;
  const MiningPlacementResult.rejected(this.rejection, {this.target});
  final MiningDepositDefinition? target;
  final MiningPlacementRejection? rejection;
  bool get isAllowed => rejection == null;
}

MiningDepositDefinition? uniqueAdjacentDeposit({
  required List<MiningDepositDefinition> deposits,
  required MiningGridCell cell,
}) {
  final adjacent = deposits
      .where((deposit) => deposit.isOrthogonallyAdjacent(cell))
      .toList(growable: false);
  return adjacent.length == 1 ? adjacent.single : null;
}

/// Footprint equals band index + 1, so a deposit is open once the site's
/// derived [openBands] reaches it. The decoder and views share this predicate
/// without importing content.
bool isMiningBandOpen({required int footprint, required int openBands}) =>
    footprint <= openBands;

Set<MiningGridCell> miningPerimeterCells({
  required int gridWidth,
  required int gridHeight,
  required List<MiningDepositDefinition> deposits,
  required MiningDepositDefinition target,
}) {
  final candidates = <MiningGridCell>[];
  for (var i = 0; i < target.size; i++) {
    candidates
      ..add(MiningGridCell(target.x + i, target.y - 1))
      ..add(MiningGridCell(target.x + i, target.y + target.size))
      ..add(MiningGridCell(target.x - 1, target.y + i))
      ..add(MiningGridCell(target.x + target.size, target.y + i));
  }
  bool inBounds(MiningGridCell cell) =>
      cell.x >= 0 && cell.x < gridWidth && cell.y >= 0 && cell.y < gridHeight;
  return candidates
      .where(
        (cell) =>
            inBounds(cell) &&
            !deposits.any((deposit) => deposit.contains(cell)) &&
            uniqueAdjacentDeposit(deposits: deposits, cell: cell) == target,
      )
      .toSet();
}

/// The one player-facing message for a rejected placement. Ambiguous
/// adjacency is an authored property of the compact layout, so it reads as an
/// ordinary blocked tap instead of a fatal authoring error.
String miningPlacementRejectionMessage(MiningPlacementResult result) =>
    switch (result.rejection!) {
      MiningPlacementRejection.siteAtCapacity =>
        'This site already has its maximum rigs.',
      MiningPlacementRejection.outsideGrid => 'Choose a valid grid cell.',
      MiningPlacementRejection.depositCell => 'Resources occupy this cell.',
      MiningPlacementRejection.rigOccupied => 'Grid cell is already occupied.',
      MiningPlacementRejection.noAdjacentDeposit =>
        'Place the rig next to a resource.',
      MiningPlacementRejection.ambiguousAdjacentDeposit =>
        'Place the rig next to a single resource.',
      MiningPlacementRejection.bandLocked =>
        'Exhaust mines in the previous band to dig deeper.',
      MiningPlacementRejection.mineAtCapacity =>
        'This resource already has its maximum rigs.',
    };

MiningPlacementResult evaluateMiningPlacement({
  required int gridWidth,
  required int gridHeight,
  required List<MiningDepositDefinition> deposits,
  required Iterable<MiningGridCell> occupiedRigCells,
  required MiningGridCell candidate,
  required int openBands,
  required int maxRigCount,
}) {
  final occupied = occupiedRigCells.toList(growable: false);
  if (occupied.length >= maxRigCount) {
    return const MiningPlacementResult.rejected(
      MiningPlacementRejection.siteAtCapacity,
    );
  }
  if (candidate.x < 0 ||
      candidate.x >= gridWidth ||
      candidate.y < 0 ||
      candidate.y >= gridHeight) {
    return const MiningPlacementResult.rejected(
      MiningPlacementRejection.outsideGrid,
    );
  }

  final containing = deposits
      .where((deposit) => deposit.contains(candidate))
      .toList(growable: false);
  if (containing.isNotEmpty) {
    return MiningPlacementResult.rejected(
      MiningPlacementRejection.depositCell,
      target: containing.length == 1 ? containing.single : null,
    );
  }
  if (occupied.contains(candidate)) {
    return const MiningPlacementResult.rejected(
      MiningPlacementRejection.rigOccupied,
    );
  }

  final adjacent = deposits
      .where((deposit) => deposit.isOrthogonallyAdjacent(candidate))
      .toList(growable: false);
  if (adjacent.isEmpty) {
    return const MiningPlacementResult.rejected(
      MiningPlacementRejection.noAdjacentDeposit,
    );
  }
  if (adjacent.length != 1) {
    return const MiningPlacementResult.rejected(
      MiningPlacementRejection.ambiguousAdjacentDeposit,
    );
  }

  final target = adjacent.single;
  // Footprint equals band index + 1, so the grid needs no content import to
  // share the one band predicate with the decoder and views.
  if (!isMiningBandOpen(footprint: target.size, openBands: openBands)) {
    return MiningPlacementResult.rejected(
      MiningPlacementRejection.bandLocked,
      target: target,
    );
  }
  final mineRigCount = occupied
      .where(
        (cell) =>
            uniqueAdjacentDeposit(deposits: deposits, cell: cell) == target,
      )
      .length;
  if (mineRigCount >= target.capacity) {
    return MiningPlacementResult.rejected(
      MiningPlacementRejection.mineAtCapacity,
      target: target,
    );
  }
  return MiningPlacementResult.allowed(target);
}
