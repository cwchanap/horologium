import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';

/// The resources of unlocked sites, deduplicated, in first-seen authored site
/// order.
List<ResourceType> discoveredResources(
  MiningContentRegistry content,
  Map<MiningSiteId, SiteProgress> sites,
) {
  final discovered = <ResourceType>[];
  final seen = <ResourceType>{};
  for (final planet in content.planets.values) {
    for (final site in planet.sites) {
      if ((sites[site.id]?.unlocked ?? false) && seen.add(site.resource)) {
        discovered.add(site.resource);
      }
    }
  }
  return List<ResourceType>.unmodifiable(discovered);
}
