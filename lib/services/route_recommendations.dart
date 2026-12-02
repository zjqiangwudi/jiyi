import 'dart:math';
import '../app_controller.dart';
import '../models.dart';
import 'discover_entry.dart';

class RouteCandidate {
  const RouteCandidate(
    this.route,
    this.stops, {
    this.entry,
    this.offline = false,
  });
  final HikeRecord route;
  final List<CheckIn> stops;
  final DiscoverEntry? entry;
  final bool offline;
  bool matches(String query) =>
      '${route.title} ${route.description} ${entry?.author ?? ''} ${stops.map((s) => '${s.title} ${s.note}').join(' ')}'
          .toLowerCase()
          .contains(query.trim().toLowerCase());
}

List<RouteCandidate> favoriteRoutes(
  AppController c, {
  List<DiscoverEntry> offline = const [],
}) {
  final candidates = <String, RouteCandidate>{
    for (final r in c.hikes) r.id: RouteCandidate(r, c.stopsFor(r.id)),
    for (final e in offline)
      e.route.id: RouteCandidate(e.route, e.stops, entry: e, offline: true),
    for (final e in c.discoveries)
      e.route.id: RouteCandidate(e.route, e.stops, entry: e),
  };
  return [
    for (final id in c.repository.favorites)
      if (candidates[id] != null &&
          !(c.accountFavorites[id]?.kind == 'discovery' &&
              c.accountFavorites[id]?.available == false))
        candidates[id]!,
  ];
}

/// Keep the random choice stable while scrolling, searching or changing layout.
class RouteRecommendations {
  RouteRecommendations({Random? random}) : _random = random ?? Random();
  final Random _random;
  String? _chosen;
  List<RouteCandidate> select(AppController c) {
    final favorites = favoriteRoutes(c);
    if (favorites.isNotEmpty) return favorites.take(4).toList();
    final pool = c.discoveries.isNotEmpty
        ? c.discoveries
              .map((e) => RouteCandidate(e.route, e.stops, entry: e))
              .toList()
        : c.hikes
              .where((r) => r.isDemo)
              .map((r) => RouteCandidate(r, c.stopsFor(r.id)))
              .toList();
    if (pool.isEmpty) return [];
    if (!pool.any((r) => r.route.id == _chosen)) {
      _chosen = pool[_random.nextInt(pool.length)].route.id;
    }
    return [pool.firstWhere((r) => r.route.id == _chosen)];
  }
}
