import 'geo_point.dart';

/// A user-defined stop on a route.
class Waypoint {
  /// Creates a waypoint. [pauseSeconds] is how long the simulated device
  /// dwells at this point before continuing; `0` means drive straight through.
  const Waypoint({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.pauseSeconds = 0,
  });

  /// Stable unique identifier (UUID v4).
  final String id;

  /// Human-readable label, for example a place name or "Waypoint 3".
  final String name;

  /// Latitude in degrees.
  final double lat;

  /// Longitude in degrees.
  final double lng;

  /// Dwell time at this waypoint in seconds. Never negative.
  final int pauseSeconds;

  /// This waypoint's coordinate as a [GeoPoint].
  GeoPoint get point => GeoPoint(lat, lng);

  /// Returns a copy with the given fields replaced.
  Waypoint copyWith({
    String? name,
    double? lat,
    double? lng,
    int? pauseSeconds,
  }) => Waypoint(
    id: id,
    name: name ?? this.name,
    lat: lat ?? this.lat,
    lng: lng ?? this.lng,
    pauseSeconds: pauseSeconds ?? this.pauseSeconds,
  );

  /// Deserializes a waypoint written by [toJson].
  factory Waypoint.fromJson(Map<String, dynamic> json) => Waypoint(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    lat: (json['lat'] as num).toDouble(),
    lng: (json['lng'] as num).toDouble(),
    pauseSeconds: (json['pauseSeconds'] as num?)?.toInt() ?? 0,
  );

  /// Serializes this waypoint to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'lat': lat,
    'lng': lng,
    'pauseSeconds': pauseSeconds,
  };

  @override
  bool operator ==(Object other) =>
      other is Waypoint &&
      other.id == id &&
      other.name == name &&
      other.lat == lat &&
      other.lng == lng &&
      other.pauseSeconds == pauseSeconds;

  @override
  int get hashCode => Object.hash(id, name, lat, lng, pauseSeconds);
}
