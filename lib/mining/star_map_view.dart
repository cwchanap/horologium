import 'dart:ui' show Offset;

import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/site_deck_view.dart';

enum StarMapRequirementKind { survey, mastery, surveying, cash }

/// One projected gate or survey price, with exact live values for the UI.
class StarMapRequirementView {
  const StarMapRequirementView({
    required this.kind,
    required this.have,
    required this.need,
    required this.met,
    this.masteryPlanetId,
  });

  final StarMapRequirementKind kind;
  final int have;
  final int need;
  final bool met;

  /// Set on a [StarMapRequirementKind.mastery] requirement.
  final MiningPlanetId? masteryPlanetId;
}

class StarMapResourceView {
  const StarMapResourceView({required this.resource, required this.isMined});

  final ResourceType resource;

  /// Whether this resource is in `discoveredResources`.
  final bool isMined;
}

enum StarMapRouteKind { heldHeld, heldNext, unknown }

class StarMapRouteView {
  const StarMapRouteView({
    required this.from,
    required this.to,
    required this.kind,
  });

  final MiningPlanetId from;
  final MiningPlanetId to;
  final StarMapRouteKind kind;
}

class StarMapBodyView {
  const StarMapBodyView({
    required this.id,
    required this.name,
    required this.state,
    required this.position,
    required this.resources,
    required this.commissionedCount,
    required this.siteCount,
    required this.rate,
    required this.canAct,
    required this.blockedReason,
    required this.requirements,
  });

  final MiningPlanetId id;
  final String name;
  final PlanetBodyState state;
  final Offset position;

  /// Empty until the survey reveals the body's resources.
  final List<StarMapResourceView> resources;
  final int commissionedCount;
  final int siteCount;
  final double rate;

  /// Whether this body's one map action may run now, including busy state.
  final bool canAct;

  /// First controller failure for this body's action, in controller order.
  final String? blockedReason;
  final List<StarMapRequirementView> requirements;
}

class StarMapView {
  const StarMapView({
    required this.bodies,
    required this.routes,
    required this.activeBodyId,
    required this.suggestedBodyId,
    required this.relaunchCount,
    required this.isRelaunchUnlocked,
    required this.canRelaunch,
    required this.nextSaleMultiplier,
    this.isBusy = false,
  });

  final List<StarMapBodyView> bodies;
  final List<StarMapRouteView> routes;
  final MiningPlanetId activeBodyId;

  /// The body the sheet opens on when the player has not selected another.
  final MiningPlanetId suggestedBodyId;

  /// Derived read-model values for Relaunch, computed from display state.
  final int relaunchCount;
  final bool isRelaunchUnlocked;
  final bool canRelaunch;
  final double nextSaleMultiplier;
  final bool isBusy;

  StarMapBodyView body(MiningPlanetId id) =>
      bodies.singleWhere((view) => view.id == id);

  static StarMapView from({
    required MiningSave state,
    required MiningContentRegistry content,
    bool isBusy = false,
  }) {
    final commissionedSiteIds = <MiningSiteId>{
      for (final entry in state.sites.entries)
        if (entry.value.commissioned) entry.key,
    };
    final discovered = discoveredResources(content, state.sites).toSet();
    final bodies = <StarMapBodyView>[
      for (final definition in content.planets.values)
        _bodyView(
          state,
          content,
          definition,
          commissionedSiteIds,
          discovered,
          isBusy: isBusy,
        ),
    ];
    final states = {for (final body in bodies) body.id: body.state};
    final activeBodyId = state.activePlanetId;
    final isRelaunchUnlocked = content.isPlanetMastered(
      content.finalPlanetId,
      commissionedSiteIds,
    );

    return StarMapView(
      bodies: List<StarMapBodyView>.unmodifiable(bodies),
      routes: List<StarMapRouteView>.unmodifiable([
        for (final (from, to) in content.routes)
          StarMapRouteView(
            from: from,
            to: to,
            kind: _routeKind(states[from]!, states[to]!),
          ),
      ]),
      activeBodyId: activeBodyId,
      suggestedBodyId: _suggestedBodyId(
        bodies,
        activeBodyId,
        content,
        commissionedSiteIds,
      ),
      relaunchCount: state.relaunchCount,
      isRelaunchUnlocked: isRelaunchUnlocked,
      canRelaunch: isRelaunchUnlocked && !isBusy,
      nextSaleMultiplier: MiningContentRegistry.saleMultiplier(
        state.relaunchCount + 1,
      ),
      isBusy: isBusy,
    );
  }

  static StarMapBodyView _bodyView(
    MiningSave state,
    MiningContentRegistry content,
    MiningPlanetDefinition definition,
    Set<MiningSiteId> commissionedSiteIds,
    Set<ResourceType> discovered, {
    required bool isBusy,
  }) {
    final id = definition.id;
    final bodyState = planetBodyState(
      content,
      state.unlockedPlanetIds,
      state.surveyedPlanetIds,
      id,
    );
    final commissionedCount = definition.sites
        .where((site) => commissionedSiteIds.contains(site.id))
        .length;
    var rate = 0.0;
    for (final site in definition.sites) {
      rate += SiteMetrics.of(
        content: content,
        site: site,
        progress: state.sites[site.id]!,
        technology: state.technology,
      ).rate;
    }
    final requirements = _requirements(
      state,
      content,
      definition,
      bodyState,
      commissionedSiteIds,
    );
    final blockedReason = _blockedReason(
      state,
      content,
      definition,
      bodyState,
      commissionedSiteIds,
    );
    final showResources =
        bodyState == PlanetBodyState.surveyed ||
        bodyState == PlanetBodyState.reached;
    final canAct = switch (bodyState) {
      PlanetBodyState.unknown => false,
      PlanetBodyState.detected ||
      PlanetBodyState.surveyed => blockedReason == null && !isBusy,
      PlanetBodyState.reached => !isBusy && id != state.activePlanetId,
    };

    return StarMapBodyView(
      id: id,
      name: definition.name,
      state: bodyState,
      position: definition.mapPosition,
      resources: List<StarMapResourceView>.unmodifiable([
        if (showResources)
          for (final site in definition.sites)
            StarMapResourceView(
              resource: site.resource,
              isMined: discovered.contains(site.resource),
            ),
      ]),
      commissionedCount: commissionedCount,
      siteCount: definition.sites.length,
      rate: rate,
      canAct: canAct,
      blockedReason: blockedReason,
      requirements: List<StarMapRequirementView>.unmodifiable(requirements),
    );
  }

  static List<StarMapRequirementView> _requirements(
    MiningSave state,
    MiningContentRegistry content,
    MiningPlanetDefinition definition,
    PlanetBodyState bodyState,
    Set<MiningSiteId> commissionedSiteIds,
  ) {
    switch (bodyState) {
      case PlanetBodyState.unknown:
        return const [];
      case PlanetBodyState.detected:
        return [
          StarMapRequirementView(
            kind: StarMapRequirementKind.survey,
            have: state.cash,
            need: definition.surveyCost,
            met: state.cash >= definition.surveyCost,
          ),
        ];
      case PlanetBodyState.surveyed:
        return _unlockRequirements(
          state,
          content,
          definition,
          commissionedSiteIds,
          reached: false,
        );
      case PlanetBodyState.reached:
        return _unlockRequirements(
          state,
          content,
          definition,
          commissionedSiteIds,
          reached: true,
        );
    }
  }

  static List<StarMapRequirementView> _unlockRequirements(
    MiningSave state,
    MiningContentRegistry content,
    MiningPlanetDefinition definition,
    Set<MiningSiteId> commissionedSiteIds, {
    required bool reached,
  }) {
    final requiredMasteryPlanetId = definition.unlockRequiredMasteryPlanetId;
    if (requiredMasteryPlanetId == null) return const [];
    final requiredPlanet = content.planet(requiredMasteryPlanetId);
    final requiredCommissioned = requiredPlanet.sites
        .where((site) => commissionedSiteIds.contains(site.id))
        .length;
    return [
      StarMapRequirementView(
        kind: StarMapRequirementKind.mastery,
        have: requiredCommissioned,
        need: requiredPlanet.sites.length,
        met: content.isPlanetMastered(
          requiredMasteryPlanetId,
          commissionedSiteIds,
        ),
        masteryPlanetId: requiredMasteryPlanetId,
      ),
      StarMapRequirementView(
        kind: StarMapRequirementKind.surveying,
        have: state.technology.surveying,
        need: definition.unlockRequiredSurveyingLevel,
        met:
            state.technology.surveying >=
            definition.unlockRequiredSurveyingLevel,
      ),
      if (definition.unlockCashCost > 0)
        StarMapRequirementView(
          kind: StarMapRequirementKind.cash,
          have: state.cash,
          need: definition.unlockCashCost,
          met: reached || state.cash >= definition.unlockCashCost,
        ),
    ];
  }

  static String? _blockedReason(
    MiningSave state,
    MiningContentRegistry content,
    MiningPlanetDefinition definition,
    PlanetBodyState bodyState,
    Set<MiningSiteId> commissionedSiteIds,
  ) {
    switch (bodyState) {
      case PlanetBodyState.unknown:
      case PlanetBodyState.reached:
        return null;
      case PlanetBodyState.detected:
        if (state.cash < definition.surveyCost) return 'Not enough cash.';
        return null;
      case PlanetBodyState.surveyed:
        final requiredMasteryPlanetId =
            definition.unlockRequiredMasteryPlanetId;
        if (requiredMasteryPlanetId == null) {
          return 'Planet cannot be unlocked.';
        }
        if (!content.isPlanetMastered(
          requiredMasteryPlanetId,
          commissionedSiteIds,
        )) {
          return 'Commission every '
              '${content.planet(requiredMasteryPlanetId).name} site first.';
        }
        if (state.technology.surveying <
            definition.unlockRequiredSurveyingLevel) {
          return 'Requires Surveying '
              '${definition.unlockRequiredSurveyingLevel}.';
        }
        if (state.cash < definition.unlockCashCost) {
          return 'Not enough cash.';
        }
        return null;
    }
  }

  static StarMapRouteKind _routeKind(PlanetBodyState from, PlanetBodyState to) {
    final fromHeld = from == PlanetBodyState.reached;
    final toHeld = to == PlanetBodyState.reached;
    if (fromHeld && toHeld) return StarMapRouteKind.heldHeld;
    if (fromHeld != toHeld) return StarMapRouteKind.heldNext;
    return StarMapRouteKind.unknown;
  }

  static MiningPlanetId _suggestedBodyId(
    List<StarMapBodyView> bodies,
    MiningPlanetId activeBodyId,
    MiningContentRegistry content,
    Set<MiningSiteId> commissionedSiteIds,
  ) {
    for (final body in bodies) {
      if (body.state == PlanetBodyState.reached &&
          body.id != activeBodyId &&
          !content.isPlanetMastered(body.id, commissionedSiteIds)) {
        return body.id;
      }
    }
    for (final state in const [
      PlanetBodyState.surveyed,
      PlanetBodyState.detected,
    ]) {
      for (final body in bodies) {
        if (body.state == state) return body.id;
      }
    }
    return activeBodyId;
  }
}
