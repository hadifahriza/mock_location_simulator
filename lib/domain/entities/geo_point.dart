/// An immutable WGS84 coordinate used throughout the domain layer.
///
/// The domain layer deliberately does not depend on map packages such as
/// `latlong2`, so it stays easy to unit test and to reuse in other front ends.
class GeoPoint {
  /// Creates a coordinate from a [lat]itude and [lng] (longitude) in degrees.
  const GeoPoint(this.lat, this.lng);

  /// Latitude in degrees, positive north of the equator.
  final double lat;

  /// Longitude in degrees, positive east of Greenwich.
  final double lng;

  /// Deserializes a point written by [toJson].
  factory GeoPoint.fromJson(Map<String, dynamic> json) => GeoPoint(
    (json['lat'] as num).toDouble(),
    (json['lng'] as num).toDouble(),
  );

  /// Serializes this point as `{"lat": .., "lng": ..}`.
  Map<String, dynamic> toJson() => {'lat': lat, 'lng': lng};

  /// Compact `[lat, lng]` form, used for long polylines to keep files small.
  List<double> toPair() => [lat, lng];

  /// Reads the compact form written by [toPair].
  factory GeoPoint.fromPair(List<dynamic> pair) =>
      GeoPoint((pair[0] as num).toDouble(), (pair[1] as num).toDouble());

  @override
  bool operator ==(Object other) =>
      other is GeoPoint && other.lat == lat && other.lng == lng;

  @override
  int get hashCode => Object.hash(lat, lng);

  @override
  String toString() =>
      'GeoPoint(${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)})';
}
