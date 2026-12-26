import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_deck_view.dart';

/// A site's pin state on the world map, read off its Site Deck stage.
enum WorldMapPinState { locked, prospect, surveyed, built, commissioned }

/// The "needs you" tag a pin can carry: full cargo or idle rigs.
enum WorldMapPinAlert { full, idle }

/// One site pin: where it sits and which state and alert it shows.
class WorldMapPinView {
  const WorldMapPinView({
    required this.id,
    required this.name,
    required this.resource,
    required this.state,
    required this.alert,
    required this.location,
  });

  final MiningSiteId id;
  final String name;
  final ResourceType resource;
  final WorldMapPinState state;
  final WorldMapPinAlert? alert;
  final MiningSiteLocation location;
}

/// Presentation projection of a body's world map: the Site Deck's site cards
/// as pins. It adds no legality rule of its own; the site sheet reads the same
/// card the list does.
class WorldMapView {
  const WorldMapView({required this.mapAsset, required this.pins});

  /// The body's map art; null when the body has no map.
  final String? mapAsset;
  final List<WorldMapPinView> pins;

  static WorldMapView from(SiteDeckView deck) => WorldMapView(
    mapAsset: deck.mapAsset,
    pins: List<WorldMapPinView>.unmodifiable([
      for (final card in deck.sites)
        if (card.definition.location case final location?)
          WorldMapPinView(
            id: card.id,
            name: card.name,
            resource: card.definition.resource,
            state: _stateOf(card),
            alert: _alertOf(card),
            location: location,
          ),
    ]),
  );

  static WorldMapPinState _stateOf(MiningSiteCardView card) =>
      switch (card.stage) {
        // A prospect locks only on its previous site or a Surveying level;
        // cash and busy leave it a prospect.
        MiningSiteStage.prospect =>
          card.waitsForSite != null || card.waitsForSurveyingLevel != null
              ? WorldMapPinState.locked
              : WorldMapPinState.prospect,
        MiningSiteStage.surveyed => WorldMapPinState.surveyed,
        MiningSiteStage.built =>
          card.isCommissioned
              ? WorldMapPinState.commissioned
              : WorldMapPinState.built,
      };

  /// Only built pins carry an alert: FULL is full cargo; IDLE is rigs on a
  /// dry mine or a commissioned site with no rigs — the same idle the Site
  /// Deck reports. FULL wins when both hold, and a built uncommissioned site
  /// with no rigs has neither.
  static WorldMapPinAlert? _alertOf(MiningSiteCardView card) {
    if (!card.isBuilt) return null;
    if (card.isCargoFull) return WorldMapPinAlert.full;
    if (card.idleRigCount > 0 || card.state == MiningSiteCardState.idle) {
      return WorldMapPinAlert.idle;
    }
    return null;
  }
}
