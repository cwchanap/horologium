import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';

import '../support/mining_grid_fixtures.dart';

MiningSave stateWith({
  int? cash,
  Map<DockBayId, RigTier?>? bays,
  Map<DockBayId, RigTier?>? lunarBays,
  Map<MiningSiteId, SiteProgress>? sites,
  MiningPlanetId? activePlanetId,
}) {
  final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
  return initial.copyWith(
    cash: cash,
    activePlanetId: activePlanetId,
    docks: {
      ...initial.docks,
      MiningPlanetId.homeworld: {
        ...initial.docks[MiningPlanetId.homeworld]!,
        ...?bays,
      },
      if (lunarBays != null)
        MiningPlanetId.lunarFrontier: {
          ...initial.docks[MiningPlanetId.lunarFrontier]!,
          ...lunarBays,
        },
    },
    sites: sites == null ? null : {...initial.sites, ...sites},
  );
}

void main() {
  final content = MiningContentRegistry.stellarMining();

  test('projects every closed dock bay and the selected merge target', () {
    final view = FleetDockView.from(
      state: MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26)),
      content: content,
      selectedBayId: DockBayId.b1,
      isBusy: false,
    );

    expect(view.bays.keys, DockBayId.values);
    expect(view.bays[DockBayId.b1]!.isSelected, isTrue);
    expect(view.bays[DockBayId.b2]!.canMergeWithSelection, isTrue);
    expect(view.bays[DockBayId.b3]!.rig, isNull);
    expect(view.spawnCost, 25);
    expect(view.canSpawn, isTrue);
    expect(view.spawnDisabledReason, isNull);
    expect(
      () => view.bays[DockBayId.b1] = view.bays[DockBayId.b1]!,
      throwsUnsupportedError,
    );
  });

  test('reports full, poor, and busy spawn reasons', () {
    final full = FleetDockView.from(
      state: stateWith(
        bays: {for (final bay in DockBayId.values) bay: RigTier.t1},
      ),
      content: content,
      selectedBayId: null,
      isBusy: false,
    );
    expect(full.canSpawn, isFalse);
    expect(full.spawnDisabledReason, 'Dock is full.');

    final poor = FleetDockView.from(
      state: stateWith(cash: 24, bays: {DockBayId.b3: null}),
      content: content,
      selectedBayId: null,
      isBusy: false,
    );
    expect(poor.canSpawn, isFalse);
    expect(poor.spawnDisabledReason, 'Need 25 cash.');

    final busy = FleetDockView.from(
      state: stateWith(),
      content: content,
      selectedBayId: DockBayId.b1,
      isBusy: true,
    );
    expect(busy.canSpawn, isFalse);
    expect(busy.spawnDisabledReason, 'Finishing previous action…');
    expect(busy.bays[DockBayId.b2]!.canMergeWithSelection, isFalse);
  });

  test('derives the homeworld spawn offer and Build skip from owned tiers', () {
    FleetDockView viewFor({int? cash, Map<DockBayId, RigTier?>? bays}) =>
        FleetDockView.from(
          state: stateWith(cash: cash, bays: bays),
          content: content,
          selectedBayId: null,
          isBusy: false,
        );

    // No T5 on the planet: T1 at 25, Build candidates start at T2.
    final poor = viewFor(cash: 24);
    expect(poor.spawnTier, RigTier.t1);
    expect(poor.spawnCost, 25);
    expect(poor.spawnDisabledReason, 'Need 25 cash.');
    expect(poor.spawnHint, 'Need 25 cash.');
    expect(poor.bestAffordableTier, isNull);
    expect(poor.buildHint, isNull);

    final starter = viewFor(cash: 25);
    expect(starter.canSpawn, isTrue);
    expect(starter.spawnHint, 'Spawn a T1 rig for 25 cash.');
    expect(starter.bestAffordableTier, isNull);

    final withBuild = viewFor(cash: 50);
    expect(withBuild.spawnTier, RigTier.t1);
    expect(withBuild.spawnCost, 25);
    expect(withBuild.bestAffordableTier, RigTier.t2);
    expect(withBuild.buildCost, 50);
    expect(withBuild.buildHint, 'Build a T2 rig for 50 cash.');

    // A docked T5 raises the offer to T2/50 and Build skips to T3+.
    RigTier? buildAt(int cash) => viewFor(
      cash: cash,
      bays: {DockBayId.b3: RigTier.t5},
    ).bestAffordableTier;
    final gated = viewFor(cash: 49, bays: {DockBayId.b3: RigTier.t5});
    expect(gated.spawnTier, RigTier.t2);
    expect(gated.spawnCost, 50);
    expect(gated.spawnDisabledReason, 'Need 50 cash.');
    expect(gated.bestAffordableTier, isNull);

    final offered = viewFor(cash: 50, bays: {DockBayId.b3: RigTier.t5});
    expect(offered.spawnHint, 'Spawn a T2 rig for 50 cash.');
    expect(offered.bestAffordableTier, isNull);
    expect(
      viewFor(cash: 99, bays: {DockBayId.b3: RigTier.t5}).bestAffordableTier,
      isNull,
    );
    expect(buildAt(100), RigTier.t3);
    expect(
      viewFor(cash: 100, bays: {DockBayId.b3: RigTier.t5}).buildHint,
      'Build a T3 rig for 100 cash.',
    );
    expect(buildAt(200), RigTier.t4);
    expect(buildAt(400), RigTier.t5);
  });

  test('placed and off-planet T5 rigs follow the same derived rule', () {
    final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
    // A T5 placed on Landing Basin raises the homeworld offer with no dock T5.
    final placed = FleetDockView.from(
      state: stateWith(
        cash: 50,
        sites: {
          MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
              .copyWith(
                rigPlacements: [
                  MiningRigPlacement(
                    tier: RigTier.t5,
                    cell: firstPlayableCell(
                      content.site(MiningSiteId.landingBasin),
                    ),
                  ),
                ],
              ),
        },
      ),
      content: content,
      selectedBayId: null,
      isBusy: false,
    );
    expect(placed.spawnTier, RigTier.t2);
    expect(placed.spawnCost, 50);

    // A T5 docked on Lunar leaves the homeworld offer at T1/25.
    final offPlanet = FleetDockView.from(
      state: stateWith(lunarBays: {DockBayId.b1: RigTier.t5}),
      content: content,
      selectedBayId: null,
      isBusy: false,
    );
    expect(offPlanet.spawnTier, RigTier.t1);
    expect(offPlanet.spawnCost, 25);

    // Frontier prices come from the same rule through rigCost.
    FleetDockView planetViewFor(MiningPlanetId planet) => FleetDockView.from(
      state: stateWith(activePlanetId: planet),
      content: content,
      selectedBayId: null,
      isBusy: false,
    );
    expect(planetViewFor(MiningPlanetId.lunarFrontier).spawnCost, 40000);
    final lunarT5 = FleetDockView.from(
      state: stateWith(
        activePlanetId: MiningPlanetId.lunarFrontier,
        lunarBays: {DockBayId.b1: RigTier.t5},
      ),
      content: content,
      selectedBayId: null,
      isBusy: false,
    );
    expect(lunarT5.spawnTier, RigTier.t2);
    expect(lunarT5.spawnCost, 80000);
    for (final planet in MiningPlanetId.values) {
      final view = planetViewFor(planet);
      expect(
        view.spawnCost,
        content.rigCost(planet, view.spawnTier),
        reason: planet.name,
      );
    }
  });

  test('full dock and busy states keep their priority over tier and cash', () {
    // The specified T5/full-dock scenario: the owned T5 offers an
    // affordable T2, but the full dock disables Spawn and hides Build even
    // with cash.
    final full = FleetDockView.from(
      state: stateWith(
        cash: 1000,
        bays: {for (final bay in DockBayId.values) bay: RigTier.t5},
      ),
      content: content,
      selectedBayId: null,
      isBusy: false,
    );
    expect(full.spawnTier, RigTier.t2);
    expect(full.spawnCost, 50);
    expect(full.canSpawn, isFalse);
    expect(full.spawnDisabledReason, 'Dock is full.');
    expect(full.spawnHint, 'Dock is full.');
    expect(full.bestAffordableTier, isNull);
    expect(full.canBuild, isFalse);

    final busy = FleetDockView.from(
      state: stateWith(cash: 1000, bays: {DockBayId.b3: RigTier.t5}),
      content: content,
      selectedBayId: null,
      isBusy: true,
    );
    expect(busy.spawnDisabledReason, 'Finishing previous action…');
    expect(busy.spawnHint, 'Finishing previous action…');
    expect(busy.canBuild, isFalse);
    expect(busy.buildHint, 'Finishing previous action…');

    // Busy wins over a full dock even with cash…
    final busyFull = FleetDockView.from(
      state: stateWith(
        cash: 1000,
        bays: {for (final bay in DockBayId.values) bay: RigTier.t5},
      ),
      content: content,
      selectedBayId: null,
      isBusy: true,
    );
    expect(busyFull.spawnDisabledReason, 'Finishing previous action…');
    expect(busyFull.spawnHint, 'Finishing previous action…');
    expect(busyFull.canBuild, isFalse);

    // …and over insufficient cash (24 < the T2 price of 50) on an open
    // dock.
    final busyPoor = FleetDockView.from(
      state: stateWith(cash: 24, bays: {DockBayId.b3: RigTier.t5}),
      content: content,
      selectedBayId: null,
      isBusy: true,
    );
    expect(busyPoor.spawnDisabledReason, 'Finishing previous action…');
    expect(busyPoor.spawnHint, 'Finishing previous action…');
    expect(busyPoor.canBuild, isFalse);
  });

  test('provides contextual bay hints for empty, selected, and merge bays', () {
    final view = FleetDockView.from(
      state: MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26)),
      content: content,
      selectedBayId: DockBayId.b1,
      isBusy: false,
    );

    expect(view.bays[DockBayId.b1]!.hint, contains('Selected'));
    expect(view.bays[DockBayId.b2]!.hint, 'Merge with selected bay.');
    expect(view.bays[DockBayId.b3]!.hint, contains('Empty'));
  });

  test('resolves dockHint for every dock instruction state', () {
    FleetDockView viewFor({
      Map<DockBayId, RigTier?>? bays,
      DockBayId? selectedBayId,
    }) => FleetDockView.from(
      state: stateWith(bays: bays),
      content: content,
      selectedBayId: selectedBayId,
      isBusy: false,
    );

    expect(viewFor().dockHint, 'TAP A RIG, THEN A HIGHLIGHTED CELL');

    // The initial homeworld dock holds T1 rigs in b1 and b2.
    for (final tier in const [RigTier.t1, RigTier.t2, RigTier.t3, RigTier.t4]) {
      final hint = viewFor(
        bays: {DockBayId.b1: tier},
        selectedBayId: DockBayId.b1,
      ).dockHint;
      expect(hint, 'DEPLOY · UPGRADE · MERGE', reason: tier.name);
      for (final action in const ['DEPLOY', 'UPGRADE', 'MERGE']) {
        expect(hint, contains(action), reason: '${tier.name} $action');
      }
    }
    final t5Hint = viewFor(
      bays: {DockBayId.b1: RigTier.t5},
      selectedBayId: DockBayId.b1,
    ).dockHint;
    expect(t5Hint, 'TAP A HIGHLIGHTED CELL');
    // T5 is the ceiling: the deploy-only hint must not offer impossible actions.
    expect(t5Hint, isNot(contains('UPGRADE')));
    expect(t5Hint, isNot(contains('MERGE')));

    for (final view in [
      viewFor(),
      viewFor(selectedBayId: DockBayId.b1),
      viewFor(bays: {DockBayId.b1: RigTier.t5}, selectedBayId: DockBayId.b1),
    ]) {
      expect(view.dockHint, isNot(contains('NODE')));
    }
  });

  test('highlights merge targets through the shared merge rule', () {
    final view = FleetDockView.from(
      state: stateWith(
        bays: {
          DockBayId.b1: RigTier.t5,
          DockBayId.b2: RigTier.t5,
          DockBayId.b3: RigTier.t3,
        },
      ),
      content: content,
      selectedBayId: DockBayId.b1,
      isBusy: false,
    );

    expect(view.bays[DockBayId.b2]!.canMergeWithSelection, isFalse);
    expect(view.bays[DockBayId.b3]!.canMergeWithSelection, isFalse);
  });

  test('derives the best affordable build tier from cash and a free bay', () {
    FleetDockView viewFor({
      int? cash,
      Map<DockBayId, RigTier?>? bays,
      bool isBusy = false,
    }) => FleetDockView.from(
      state: stateWith(cash: cash, bays: bays),
      content: content,
      selectedBayId: null,
      isBusy: isBusy,
    );

    expect(viewFor(cash: 49).bestAffordableTier, isNull);
    expect(viewFor(cash: 50).bestAffordableTier, RigTier.t2);
    expect(viewFor(cash: 199).bestAffordableTier, RigTier.t3);
    expect(viewFor(cash: 1000).bestAffordableTier, RigTier.t5);

    final build = viewFor(cash: 200);
    expect(build.bestAffordableTier, RigTier.t4);
    expect(build.buildCost, 200);
    expect(build.canBuild, isTrue);
    expect(build.buildHint, 'Build a T4 rig for 200 cash.');

    final full = viewFor(
      cash: 1000,
      bays: {for (final bay in DockBayId.values) bay: RigTier.t1},
    );
    expect(full.bestAffordableTier, isNull);
    expect(full.canBuild, isFalse);

    final busy = viewFor(cash: 1000, isBusy: true);
    expect(busy.bestAffordableTier, RigTier.t5);
    expect(busy.canBuild, isFalse);
    expect(busy.buildHint, 'Finishing previous action…');
  });

  test('busy state keeps the merge flag off without a merge hint', () {
    final busy = FleetDockView.from(
      state: stateWith(),
      content: content,
      selectedBayId: DockBayId.b1,
      isBusy: true,
    );

    expect(busy.bays[DockBayId.b2]!.canMergeWithSelection, isFalse);
    expect(busy.bays[DockBayId.b2]!.hint, isNot(contains('Merge')));
  });

  test('projects the explicit drag bay over an unrelated tap selection', () {
    // A dragged T1 must not inherit the T5 tap selection's deploy-only hint
    // or its swap-only merge rule.
    final view = FleetDockView.from(
      state: stateWith(bays: {DockBayId.b2: RigTier.t1}),
      content: content,
      selectedBayId: DockBayId.b2,
      isBusy: false,
    );

    expect(view.selectedBayId, DockBayId.b2);
    expect(view.bays[DockBayId.b2]!.isSelected, isTrue);
    expect(view.bays[DockBayId.b1]!.isSelected, isFalse);
    expect(view.bays[DockBayId.b1]!.canMergeWithSelection, isTrue);
    expect(view.dockHint, 'DEPLOY · UPGRADE · MERGE');

    final t5Source = FleetDockView.from(
      state: stateWith(bays: {DockBayId.b1: RigTier.t5}),
      content: content,
      selectedBayId: DockBayId.b1,
      isBusy: false,
    );
    expect(t5Source.dockHint, 'TAP A HIGHLIGHTED CELL');
    expect(t5Source.bays[DockBayId.b2]!.canMergeWithSelection, isFalse);
  });

  test('a spawned selection offers no tap merge but keeps deploy', () {
    final view = FleetDockView.from(
      state: stateWith(bays: {DockBayId.b2: RigTier.t1}),
      content: content,
      selectedBayId: DockBayId.b2,
      isBusy: false,
      mergeByTap: false,
    );

    expect(view.bays[DockBayId.b2]!.isSelected, isTrue);
    expect(view.bays[DockBayId.b1]!.canMergeWithSelection, isFalse);
    expect(view.bays[DockBayId.b1]!.hint, 'T1 rig.');
    expect(view.dockHint, 'DEPLOY · UPGRADE');
  });
}
