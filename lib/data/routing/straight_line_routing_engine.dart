import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';

/// Connects waypoints with straight great-circle segments.
///
/// Works offline and never fails. It is used only when the user selects it
/// in Settings (open water, private land, indoor testing) and in tests. The
/// fallback chain never switches to it on its own, because a straight line
/// is not a road route.
class StraightLineRoutingEngine implements RoutingEngine {
  /// Creates the engine.
  const StraightLineRoutingEngine();

  @override
  String get id => 'straight';

  /// Returns [waypoints] joined by straight lines. Never throws.
  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) async => RoutedPath.fromPoints(List.of(waypoints), source: id);
}
