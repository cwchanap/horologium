import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';

void main() {
  testWidgets('the long press that fires binds its own pointer and token', (
    tester,
  ) async {
    final claim = MiningRigDragClaim();
    MiningRigDragSource? owner;
    DragTargetDetails<MiningRigDragData>? dropDetails;
    const cell = MiningGridCell(1, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DragTarget<MiningRigDragData>(
            onAcceptWithDetails: (details) => dropDetails = details,
            builder: (context, candidateData, rejectedData) => Center(
              child: MiningRigLongPressDraggable(
                claim: claim,
                dataBuilder: (binding) =>
                    MiningRigDragData.cell(binding, cell, RigTier.t1),
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: const MiningRigDragGhost(tier: RigTier.t1),
                onDragEnd: (_) => claim.end(),
                onDragStarted: () {
                  final binding = claim.binding!;
                  owner = MiningRigDragSource(
                    session: binding.session,
                    pointer: binding.pointer,
                    tier: RigTier.t1,
                    siteId: MiningSiteId.landingBasin,
                    planetId: MiningPlanetId.homeworld,
                    cell: cell,
                  );
                },
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox(
                    key: const Key('rig-source'),
                    width: 160,
                    height: 160,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final point = tester.getCenter(find.byKey(const Key('rig-source')));
    final disqualified = await tester.startGesture(point, pointer: 11);
    await tester.pump(const Duration(milliseconds: 100));
    final firing = await tester.startGesture(point, pointer: 12);
    await tester.pump(const Duration(milliseconds: 100));

    // The first finger moves past the long-press slop without lifting, so its
    // own timer never starts a drag. The second finger's timer is the one that
    // fires, and the avatar must carry that pointer rather than the oldest
    // finger still down.
    await disqualified.moveBy(const Offset(30, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(owner, isNotNull);
    expect(owner!.pointer, 12);
    expect(claim.binding, isNotNull);
    expect(claim.binding!.pointer, 12);
    expect(identical(claim.binding!.session, owner!.session), isTrue);

    // Cancelling the disqualified finger cannot clear the firing gesture.
    await disqualified.cancel();
    await tester.pump();
    expect(claim.binding, isNotNull);
    expect(claim.binding!.pointer, 12);

    await firing.up();
    await tester.pump();
    expect(dropDetails, isNotNull);
    expect(dropDetails!.data.binding.pointer, 12);
    expect(
      identical(dropDetails!.data.binding.session, owner!.session),
      isTrue,
    );
    expect(claim.binding, isNull, reason: 'completion ends the binding');
  });
}
