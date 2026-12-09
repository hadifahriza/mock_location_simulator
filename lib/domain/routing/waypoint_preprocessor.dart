import '../../core/geo/geo_math.dart';
import '../entities/geo_point.dart';
import '../services/routing_engine.dart';

/// Waypoints checked and cleaned before they are sent to a routing engine.
class PreparedWaypoints {
  /// Creates the result of [WaypointPreprocessor.prepare].
  const PreparedWaypoints({
    required this.points,
    required this.keptIndex,
    required this.mergedInto,
    required this.notices,
  });

  /// The waypoints to route through, with near-duplicates merged.
  final List<GeoPoint> points;

  /// For each entry of [points], the index of the original waypoint it came
  /// from.
  final List<int> keptIndex;

  /// For each original waypoint, the index in [points] that represents it.
  final List<int> mergedInto;

  /// User-facing notes, for example which waypoints were merged.
  final List<String> notices;
}

/// Validates waypoint coordinates and merges consecutive near-duplicates.
abstract final class WaypointPreprocessor {
  /// Consecutive waypoints closer than this are merged into one.
  static const mergeDistanceM = 5.0;

  /// Throws [RoutingException] with [RoutingFailureKind.invalidInput] if any
  /// coordinate is not finite or out of range (latitude outside -90..90,
  /// longitude outside -180..180). The message names the first bad waypoint
  /// using 1-based numbering, as the UI shows it.
  static void validate(List<GeoPoint> waypoints) {
    if (waypoints.length < 2) {
      throw const RoutingException(
        'A route needs at least two waypoints.',
        kind: RoutingFailureKind.invalidInput,
      );
    }
    for (var i = 0; i < waypoints.length; i++) {
      final p = waypoints[i];
      final validLat = p.lat.isFinite && p.lat >= -90 && p.lat <= 90;
      final validLng = p.lng.isFinite && p.lng >= -180 && p.lng <= 180;
      if (!validLat || !validLng) {
        throw RoutingException(
          'Waypoint ${i + 1} has invalid coordinates '
          '(latitude ${p.lat}, longitude ${p.lng}). Latitude must be between '
          '-90 and 90 and longitude between -180 and 180.',
          kind: RoutingFailureKind.invalidInput,
          waypointIndex: i,
        );
      }
    }
  }

  /// Validates [waypoints] and merges consecutive waypoints closer than
  /// [mergeDistanceM]. The earlier waypoint of a pair is kept.
  ///
  /// Throws [RoutingException] with [RoutingFailureKind.invalidInput] when a
  /// coordinate is invalid or fewer than two distinct places remain.
  static PreparedWaypoints prepare(List<GeoPoint> waypoints) {
    validate(waypoints);
    final points = <GeoPoint>[];
    final kept = <int>[];
    final mergedInto = <int>[];
    final notices = <String>[];
    for (var i = 0; i < waypoints.length; i++) {
      final p = waypoints[i];
      if (points.isNotEmpty &&
          GeoMath.distanceM(points.last, p) < mergeDistanceM) {
        notices.add(
          'Waypoint ${i + 1} is less than ${mergeDistanceM.round()} m from '
          'waypoint ${kept.last + 1}, so they were treated as one stop.',
        );
        mergedInto.add(points.length - 1);
        continue;
      }
      mergedInto.add(points.length);
      points.add(p);
      kept.add(i);
    }
    if (points.length < 2) {
      throw const RoutingException(
        'All waypoints are at the same place. Move at least one of them.',
        kind: RoutingFailureKind.invalidInput,
      );
    }
    return PreparedWaypoints(
      points: points,
      keptIndex: kept,
      mergedInto: mergedInto,
      notices: notices,
    );
  }
}
