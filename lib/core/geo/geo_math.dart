import 'dart:math' as math;

import '../../domain/entities/geo_point.dart';

/// Spherical-earth geometry helpers.
///
/// All functions assume a sphere with the mean Earth radius. The error versus
/// the WGS84 ellipsoid is below 0.5 %, which is far smaller than the GPS noise
/// this app simulates. See `docs/SIMULATION_ALGORITHM.md` for the formulas.
abstract final class GeoMath {
  /// Mean Earth radius in meters (IUGG).
  static const double earthRadiusM = 6371008.8;

  /// Converts degrees to radians.
  static double toRadians(double deg) => deg * math.pi / 180.0;

  /// Converts radians to degrees.
  static double toDegrees(double rad) => rad * 180.0 / math.pi;

  /// Great-circle distance in meters between [a] and [b] (Haversine formula).
  ///
  /// Haversine is numerically stable for small distances, unlike the
  /// spherical law of cosines, which matters because consecutive polyline
  /// points are often only a few meters apart.
  static double distanceM(GeoPoint a, GeoPoint b) {
    final phi1 = toRadians(a.lat);
    final phi2 = toRadians(b.lat);
    final dPhi = toRadians(b.lat - a.lat);
    final dLambda = toRadians(b.lng - a.lng);
    final h =
        math.pow(math.sin(dPhi / 2), 2) +
        math.cos(phi1) * math.cos(phi2) * math.pow(math.sin(dLambda / 2), 2);
    // Clamp guards against h drifting slightly above 1 from rounding.
    return 2 * earthRadiusM * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  /// Initial bearing (forward azimuth) from [from] to [to].
  ///
  /// Returns degrees clockwise from true north in the range `[0, 360)`.
  /// Returns `0` when both points are identical.
  static double initialBearing(GeoPoint from, GeoPoint to) {
    final phi1 = toRadians(from.lat);
    final phi2 = toRadians(to.lat);
    final dLambda = toRadians(to.lng - from.lng);
    final y = math.sin(dLambda) * math.cos(phi2);
    final x =
        math.cos(phi1) * math.sin(phi2) -
        math.sin(phi1) * math.cos(phi2) * math.cos(dLambda);
    if (x == 0 && y == 0) return 0;
    return normalizeBearing(toDegrees(math.atan2(y, x)));
  }

  /// Wraps any angle in degrees into `[0, 360)`.
  static double normalizeBearing(double deg) {
    final r = deg % 360.0;
    return r < 0 ? r + 360.0 : r;
  }

  /// Smallest absolute difference between two bearings, in `[0, 180]`.
  static double bearingDelta(double a, double b) {
    final d = (normalizeBearing(a) - normalizeBearing(b)).abs();
    return d > 180 ? 360 - d : d;
  }

  /// Point at [fraction] (0..1) of the way along the great circle from [a] to
  /// [b].
  ///
  /// Uses spherical linear interpolation so long straight-line segments (for
  /// example from the straight-line routing engine) follow the true great
  /// circle. Very short segments fall back to linear interpolation, where the
  /// difference is negligible and slerp would lose precision.
  static GeoPoint interpolate(GeoPoint a, GeoPoint b, double fraction) {
    if (fraction <= 0) return a;
    if (fraction >= 1) return b;
    final delta = distanceM(a, b) / earthRadiusM; // angular distance
    if (delta < 1e-6) {
      return GeoPoint(
        a.lat + (b.lat - a.lat) * fraction,
        a.lng + (b.lng - a.lng) * fraction,
      );
    }
    final phi1 = toRadians(a.lat), lambda1 = toRadians(a.lng);
    final phi2 = toRadians(b.lat), lambda2 = toRadians(b.lng);
    final sinDelta = math.sin(delta);
    final wa = math.sin((1 - fraction) * delta) / sinDelta;
    final wb = math.sin(fraction * delta) / sinDelta;
    final x =
        wa * math.cos(phi1) * math.cos(lambda1) +
        wb * math.cos(phi2) * math.cos(lambda2);
    final y =
        wa * math.cos(phi1) * math.sin(lambda1) +
        wb * math.cos(phi2) * math.sin(lambda2);
    final z = wa * math.sin(phi1) + wb * math.sin(phi2);
    return GeoPoint(
      toDegrees(math.atan2(z, math.sqrt(x * x + y * y))),
      toDegrees(math.atan2(y, x)),
    );
  }

  /// Destination reached by travelling [distanceM] meters from [start] along
  /// [bearingDeg].
  static GeoPoint destination(
    GeoPoint start,
    double bearingDeg,
    double distanceM,
  ) {
    final delta = distanceM / earthRadiusM;
    final theta = toRadians(bearingDeg);
    final phi1 = toRadians(start.lat);
    final lambda1 = toRadians(start.lng);
    final phi2 = math.asin(
      math.sin(phi1) * math.cos(delta) +
          math.cos(phi1) * math.sin(delta) * math.cos(theta),
    );
    final lambda2 =
        lambda1 +
        math.atan2(
          math.sin(theta) * math.sin(delta) * math.cos(phi1),
          math.cos(delta) - math.sin(phi1) * math.sin(phi2),
        );
    return GeoPoint(toDegrees(phi2), _wrapLng(toDegrees(lambda2)));
  }

  /// Offsets [p] by [northM] meters north and [eastM] meters east.
  ///
  /// Uses a local flat-earth approximation, which is accurate to millimeters
  /// for the few-meter offsets used by positional jitter.
  static GeoPoint offset(GeoPoint p, double northM, double eastM) {
    final dLat = northM / earthRadiusM;
    final dLng = eastM / (earthRadiusM * math.cos(toRadians(p.lat)));
    return GeoPoint(p.lat + toDegrees(dLat), _wrapLng(p.lng + toDegrees(dLng)));
  }

  /// Sum of segment lengths of [points] in meters.
  static double pathLengthM(List<GeoPoint> points) {
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      total += distanceM(points[i - 1], points[i]);
    }
    return total;
  }

  /// Shortest distance in meters from [p] to the polyline [points].
  ///
  /// Uses a local equirectangular projection around [p] for each segment,
  /// which is accurate to well under a meter at the sub-kilometer distances
  /// used for route validation. Returns [double.infinity] for an empty list.
  static double distanceToPolylineM(GeoPoint p, List<GeoPoint> points) {
    if (points.isEmpty) return double.infinity;
    if (points.length == 1) return distanceM(p, points.first);
    final cosLat = math.cos(toRadians(p.lat));
    (double, double) local(GeoPoint q) => (
      toRadians(_wrapLng(q.lng - p.lng)) * cosLat * earthRadiusM,
      toRadians(q.lat - p.lat) * earthRadiusM,
    );
    var best = double.infinity;
    var (ax, ay) = local(points.first);
    for (var i = 1; i < points.length; i++) {
      final (bx, by) = local(points[i]);
      final dx = bx - ax, dy = by - ay;
      final len2 = dx * dx + dy * dy;
      var t = len2 == 0 ? 0.0 : -(ax * dx + ay * dy) / len2;
      t = t.clamp(0.0, 1.0);
      final cx = ax + t * dx, cy = ay + t * dy;
      final d = math.sqrt(cx * cx + cy * cy);
      if (d < best) best = d;
      ax = bx;
      ay = by;
    }
    return best;
  }

  static double _wrapLng(double lng) => ((lng + 540) % 360) - 180;
}
