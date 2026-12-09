import 'dart:math' as math;

import '../../core/geo/geo_math.dart';
import '../entities/geo_point.dart';
import '../entities/routed_path.dart';
import '../entities/vehicle.dart';

/// Sanity checks applied to every engine result before it is accepted.
///
/// A result that fails is treated like an engine error, and the next engine
/// in the fallback chain is tried.
abstract final class RouteValidator {
  /// Extra distance allowed between a waypoint and the route, on top of the
  /// engine's reported snap distance.
  static const toleranceM = 30.0;

  /// Snap distance assumed when the engine does not report one. Matches the
  /// largest OSRM snap radius.
  static const maxSnapM = 500.0;

  /// Routes shorter than this skip the speed check: turn penalties dominate.
  static const minDistanceForSpeedCheckM = 500.0;

  /// Engines may be faster than the app's cruising speeds (motorways, free
  /// flow), so the upper bound is this multiple of the fastest vehicle that
  /// uses the profile.
  static const speedHeadroom = 2.5;

  /// Lowest plausible average speed for any profile, in km/h.
  static const minPlausibleSpeedKmh = 0.5;

  /// Highest plausible average speed for [profile] in km/h, derived from the
  /// app's vehicle catalogue.
  static double maxPlausibleSpeedKmh(RoutingProfile profile) {
    final fastest = Vehicles.all
        .where((v) => v.routingProfile == profile)
        .map((v) => v.maxSpeedKmh)
        .fold<double>(0, math.max);
    return fastest * speedHeadroom;
  }

  /// Returns why [path] is not a valid route through [waypoints] for
  /// [profile], or `null` when it is valid.
  ///
  /// Checks that the polyline has at least two points, that the distance
  /// and duration are positive and finite, that the polyline length agrees
  /// with the reported distance, that it starts and ends near the first and
  /// last waypoints and passes near every other waypoint, and that the
  /// implied average speed is plausible for [profile].
  static String? check(
    RoutedPath path,
    List<GeoPoint> waypoints,
    RoutingProfile profile,
  ) {
    final pts = path.points;
    if (pts.length < 2) return 'The route has no geometry.';
    if (!path.distanceM.isFinite || path.distanceM <= 0) {
      return 'The route distance is not positive.';
    }
    final duration = path.engineDurationS;
    if (duration != null && (!duration.isFinite || duration <= 0)) {
      return 'The route duration is not positive.';
    }

    final drawn = GeoMath.pathLengthM(pts);
    if ((drawn - path.distanceM).abs() > math.max(0.25 * path.distanceM, 200)) {
      return 'The route geometry (${drawn.round()} m) does not match the '
          'reported distance (${path.distanceM.round()} m).';
    }

    double tolerance(int i) =>
        (path.snapFor(i)?.distanceM ?? maxSnapM) + toleranceM;
    final startGap = GeoMath.distanceM(pts.first, waypoints.first);
    if (startGap > tolerance(0)) {
      return 'The route starts ${startGap.round()} m from the first waypoint.';
    }
    final last = waypoints.length - 1;
    final endGap = GeoMath.distanceM(pts.last, waypoints.last);
    if (endGap > tolerance(last)) {
      return 'The route ends ${endGap.round()} m from the last waypoint.';
    }
    for (var i = 1; i < last; i++) {
      final gap = GeoMath.distanceToPolylineM(waypoints[i], pts);
      if (gap > tolerance(i)) {
        return 'The route passes ${gap.round()} m from waypoint ${i + 1}.';
      }
    }

    if (duration != null && path.distanceM >= minDistanceForSpeedCheckM) {
      final kmh = path.distanceM / duration * 3.6;
      final max = maxPlausibleSpeedKmh(profile);
      if (kmh > max || kmh < minPlausibleSpeedKmh) {
        return 'The route\'s average speed (${kmh.toStringAsFixed(0)} km/h) '
            'is not plausible for ${profile.name} routing. The server may be '
            'using a different vehicle profile.';
      }
    }
    return null;
  }
}
