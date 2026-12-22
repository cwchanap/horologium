import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';

class TechnologyTrackView {
  const TechnologyTrackView({
    required this.track,
    required this.name,
    required this.level,
    required this.currentEffect,
    required this.nextEffect,
    required this.cost,
    required this.gateSiteName,
    required this.gateLabel,
    required this.isGateSatisfied,
    required this.isAffordable,
    required this.isMaxLevel,
    required this.disabledReason,
    this.isBusy = false,
  });

  final TechnologyTrack track;
  final String name;
  final int level;
  final String currentEffect;
  final String? nextEffect;
  final int? cost;
  final String? gateSiteName;
  final String? gateLabel;
  final bool isGateSatisfied;
  final bool isAffordable;
  final bool isMaxLevel;
  final String? disabledReason;
  final bool isBusy;

  bool get canPurchase =>
      !isBusy && !isMaxLevel && isGateSatisfied && isAffordable;
}

class TechnologySheetView {
  const TechnologySheetView({required this.tracks});

  final List<TechnologyTrackView> tracks;

  TechnologyTrackView track(TechnologyTrack track) =>
      tracks.singleWhere((view) => view.track == track);

  static TechnologySheetView from({
    required MiningSave state,
    required MiningContentRegistry content,
    bool isBusy = false,
  }) => TechnologySheetView(
    tracks: List<TechnologyTrackView>.unmodifiable([
      for (final track in TechnologyTrack.values)
        _trackView(state, content, track, isBusy: isBusy),
    ]),
  );

  static TechnologyTrackView _trackView(
    MiningSave state,
    MiningContentRegistry content,
    TechnologyTrack track, {
    bool isBusy = false,
  }) {
    final level = state.technology.levelFor(track);
    final name = _trackName(track);

    if (level >= MiningContentRegistry.maxTechnologyLevel) {
      return TechnologyTrackView(
        track: track,
        name: name,
        level: level,
        currentEffect: _effect(state, content, track, level, isNext: false),
        nextEffect: null,
        cost: null,
        gateSiteName: null,
        gateLabel: null,
        isGateSatisfied: true,
        isAffordable: true,
        isMaxLevel: true,
        disabledReason: 'Technology is at max level.',
        isBusy: isBusy,
      );
    }

    final gateSite = MiningContentRegistry.technologySiteGates[level];
    // Digging starts production before commissioning: the gate is unlocking
    // the site, not mastering it.
    final gateSatisfied = state.sites[gateSite]?.isBuilt == true;
    final cost = MiningContentRegistry.technologyCosts[level];
    final affordable = state.cash >= cost;

    return TechnologyTrackView(
      track: track,
      name: name,
      level: level,
      currentEffect: _effect(state, content, track, level, isNext: false),
      nextEffect: _effect(state, content, track, level + 1, isNext: true),
      cost: cost,
      gateSiteName: content.site(gateSite).name,
      gateLabel: technologyGateLabel(
        content,
        gateSite,
        state.unlockedPlanetIds,
      ),
      isGateSatisfied: gateSatisfied,
      isAffordable: affordable,
      isMaxLevel: false,
      disabledReason: isBusy
          ? 'Finishing previous action…'
          : !gateSatisfied
          ? technologyGateUnlockMessage(
              content,
              gateSite,
              state.unlockedPlanetIds,
            )
          : !affordable
          ? 'Need ${formatMiningCash(cost)} cash.'
          : null,
      isBusy: isBusy,
    );
  }

  static String _trackName(TechnologyTrack track) =>
      '${track.name[0].toUpperCase()}${track.name.substring(1)}';

  static String _effect(
    MiningSave state,
    MiningContentRegistry content,
    TechnologyTrack track,
    int level, {
    required bool isNext,
  }) {
    switch (track) {
      case TechnologyTrack.extraction:
        return 'Mining rate ×'
            '${MiningContentRegistry.extractionRateMultipliers[level].toStringAsFixed(2)}';
      case TechnologyTrack.logistics:
        final storage =
            MiningContentRegistry.logisticsCapacityMultipliers[level];
        final rate = MiningContentRegistry
            .extractionRateMultipliers[state.technology.extraction];
        final window = Duration(
          microseconds:
              (MiningContentRegistry.storageWindow.inMicroseconds *
                      storage /
                      rate)
                  .round(),
        );
        return 'Storage ×${storage.toStringAsFixed(2)}'
            ' · fills in ${formatMiningDuration(window)} at T1';
      case TechnologyTrack.surveying:
        final planet = content.planet(state.activePlanetId);
        final sites = <String>[
          for (final site in planet.sites)
            if (site.requiredSurveyingLevel == level &&
                state.sites[site.id]?.isBuilt != true)
              site.name,
        ];
        MiningPlanetDefinition? frontier;
        for (final candidate in content.planets.values) {
          if (!state.unlockedPlanetIds.contains(candidate.id) &&
              candidate.unlockRequiredSurveyingLevel == level) {
            frontier = candidate;
            break;
          }
        }
        if (isNext) {
          return [
            for (final name in sites) 'Reveals $name',
            if (frontier != null)
              'Needed for '
                  '${state.surveyedPlanetIds.contains(frontier.id) ? frontier.name : 'an unsurveyed body'}',
            if (sites.isEmpty && frontier == null)
              'No new site or frontier at this level',
          ].join(' · ');
        }
        return [
          for (final name in sites) '$name revealed',
          if (frontier != null)
            'Permits '
                '${state.surveyedPlanetIds.contains(frontier.id) ? frontier.name : 'an unsurveyed body'}',
          if (sites.isEmpty && frontier == null)
            'No site or frontier at this level',
        ].join(' · ');
    }
  }
}
