import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';

/// Connects waypoints with straight great-circle segments.
///
/// Works offline and never fails, so it is also the fallback for tests and
/// for areas with no road data (open water, private land, indoor testing).
class StraightLineRoutingEngine implements RoutingEngine {
  /// Creates the engine.
  const StraightLineRoutingEngine();

  @override
  String get id => 'straight';

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile,
  ) async => RoutedPath.fromPoints(List.of(waypoints), source: id);
}
