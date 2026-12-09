import '../../core/geo/geo_math.dart';
import 'geo_point.dart';

/// The road-following geometry returned by a routing engine.
class RoutedPath {
  /// Creates a routed path from its [points].
  const RoutedPath({
    required this.points,
    required this.distanceM,
    this.engineDurationS,
    this.source = 'unknown',
  });

  /// Builds a path directly from [points], computing its length.
  factory RoutedPath.fromPoints(
    List<GeoPoint> points, {
    String source = 'fixed',
  }) => RoutedPath(
    points: points,
    distanceM: GeoMath.pathLengthM(points),
    source: source,
  );

  /// Ordered polyline points from the first to the last waypoint.
  final List<GeoPoint> points;

  /// Total length in meters.
  final double distanceM;

  /// Travel time reported by the engine, if any. The app uses its own vehicle
  /// speed model for estimates; this is kept for reference and debugging.
  final double? engineDurationS;

  /// Which engine produced the path, for example `osrm` or `cache:osrm`.
  final String source;

  /// Deserializes a path written by [toJson].
  factory RoutedPath.fromJson(Map<String, dynamic> json) => RoutedPath(
    points: (json['points'] as List<dynamic>)
        .map((p) => GeoPoint.fromPair(p as List<dynamic>))
        .toList(),
    distanceM: (json['distanceM'] as num).toDouble(),
    engineDurationS: (json['engineDurationS'] as num?)?.toDouble(),
    source: json['source'] as String? ?? 'unknown',
  );

  /// Serializes this path to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'points': points.map((p) => p.toPair()).toList(),
    'distanceM': distanceM,
    if (engineDurationS != null) 'engineDurationS': engineDurationS,
    'source': source,
  };

  /// Returns a copy tagged with a different [source].
  RoutedPath withSource(String source) => RoutedPath(
    points: points,
    distanceM: distanceM,
    engineDurationS: engineDurationS,
    source: source,
  );
}
