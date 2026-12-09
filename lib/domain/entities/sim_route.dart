import 'geo_point.dart';
import 'waypoint.dart';

/// A named, saved route: the `Route` model from the project specification.
///
/// It is called `SimRoute` in code so it does not clash with Flutter's own
/// `Route` class from the navigator.
class SimRoute {
  /// Creates a route.
  const SimRoute({
    required this.id,
    required this.name,
    required this.vehicleId,
    required this.waypoints,
    required this.createdAt,
    this.geometry,
  });

  /// Stable unique identifier (UUID v4).
  final String id;

  /// Display name chosen by the user.
  final String name;

  /// Id of the [Vehicle] used for routing and speed, for example `car`.
  final String vehicleId;

  /// Ordered waypoints. A runnable route has at least two.
  final List<Waypoint> waypoints;

  /// When the route was first saved.
  final DateTime createdAt;

  /// Optional fixed geometry, for example a GPX track recorded in the field.
  ///
  /// When present, the simulation follows these points exactly and the
  /// routing engine is skipped.
  final List<GeoPoint>? geometry;

  /// Whether the route has enough points to be simulated.
  bool get isRunnable =>
      waypoints.length >= 2 || (geometry != null && geometry!.length >= 2);

  /// Returns a copy with the given fields replaced. Pass
  /// [clearGeometry] to drop a fixed geometry.
  SimRoute copyWith({
    String? name,
    String? vehicleId,
    List<Waypoint>? waypoints,
    List<GeoPoint>? geometry,
    bool clearGeometry = false,
  }) => SimRoute(
    id: id,
    name: name ?? this.name,
    vehicleId: vehicleId ?? this.vehicleId,
    waypoints: waypoints ?? this.waypoints,
    createdAt: createdAt,
    geometry: clearGeometry ? null : (geometry ?? this.geometry),
  );

  /// Deserializes a route written by [toJson].
  factory SimRoute.fromJson(Map<String, dynamic> json) => SimRoute(
    id: json['id'] as String,
    name: json['name'] as String? ?? 'Untitled route',
    vehicleId: json['vehicleId'] as String? ?? 'car',
    waypoints: (json['waypoints'] as List<dynamic>? ?? const [])
        .map((w) => Waypoint.fromJson(Map<String, dynamic>.from(w as Map)))
        .toList(),
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    geometry: (json['geometry'] as List<dynamic>?)
        ?.map((p) => GeoPoint.fromPair(p as List<dynamic>))
        .toList(),
  );

  /// Serializes this route to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'vehicleId': vehicleId,
    'waypoints': waypoints.map((w) => w.toJson()).toList(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (geometry != null) 'geometry': geometry!.map((p) => p.toPair()).toList(),
  };
}
