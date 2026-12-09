import '../entities/geo_point.dart';
import '../entities/routed_path.dart';
import '../entities/vehicle.dart';

/// Computes a road-following path through a list of waypoints.
///
/// Implementations live in `lib/data/routing/`. To add a new engine, implement
/// this interface, add a value to `RoutingEngineType`, and register it in
/// `routingEngineProvider`. See `docs/ARCHITECTURE.md`.
abstract interface class RoutingEngine {
  /// Short identifier used in cache keys and logs, for example `osrm`.
  String get id;

  /// Returns a path that visits [waypoints] in order using [profile].
  ///
  /// [waypoints] has at least two entries. Throws [RoutingException] when the
  /// engine cannot produce a route.
  Future<RoutedPath> route(List<GeoPoint> waypoints, RoutingProfile profile);
}

/// Thrown when a routing engine fails. [message] is safe to show to users.
class RoutingException implements Exception {
  /// Creates an exception with a user-facing [message].
  const RoutingException(this.message, {this.cause});

  /// User-facing description of the failure.
  final String message;

  /// Underlying error, for logs.
  final Object? cause;

  @override
  String toString() => 'RoutingException: $message';
}
