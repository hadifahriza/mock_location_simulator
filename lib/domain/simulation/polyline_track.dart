import 'dart:math' as math;

import '../../core/geo/geo_math.dart';
import '../entities/geo_point.dart';

/// A polyline with precomputed cumulative distances, so any position along it
/// can be found by distance in `O(log n)`.
class PolylineTrack {
  /// Builds a track from [points].
  ///
  /// Consecutive duplicate points are dropped: zero-length segments would make
  /// interpolation divide by zero and would produce an undefined bearing.
  /// Throws [ArgumentError] when fewer than one point remains.
  factory PolylineTrack(List<GeoPoint> points) {
    final cleaned = <GeoPoint>[];
    for (final p in points) {
      if (cleaned.isEmpty || GeoMath.distanceM(cleaned.last, p) > 0.01) {
        cleaned.add(p);
      }
    }
    if (cleaned.isEmpty) {
      throw ArgumentError.value(points, 'points', 'must not be empty');
    }
    final cumulative = List<double>.filled(cleaned.length, 0);
    for (var i = 1; i < cleaned.length; i++) {
      cumulative[i] =
          cumulative[i - 1] + GeoMath.distanceM(cleaned[i - 1], cleaned[i]);
    }
    return PolylineTrack._(List.unmodifiable(cleaned), cumulative);
  }

  PolylineTrack._(this.points, this._cumulative);

  /// The cleaned polyline points.
  final List<GeoPoint> points;

  /// `_cumulative[i]` is the distance from the start to `points[i]`.
  final List<double> _cumulative;

  /// Total length in meters.
  double get lengthM => _cumulative.last;

  /// Index of the segment containing [distanceM]: the segment runs from
  /// `points[i]` to `points[i + 1]`.
  int segmentIndexAt(double distanceM) {
    if (points.length < 2 || distanceM <= 0) return 0;
    if (distanceM >= lengthM) return points.length - 2;
    // Binary search for the last cumulative distance <= distanceM.
    var lo = 0, hi = _cumulative.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_cumulative[mid] <= distanceM) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo.clamp(0, points.length - 2);
  }

  /// The point [distanceM] meters from the start. Distances outside
  /// `[0, lengthM]` are clamped to the ends.
  GeoPoint positionAt(double distanceM) {
    if (points.length == 1 || distanceM <= 0) return points.first;
    if (distanceM >= lengthM) return points.last;
    final i = segmentIndexAt(distanceM);
    final segLen = _cumulative[i + 1] - _cumulative[i];
    final f = segLen == 0 ? 0.0 : (distanceM - _cumulative[i]) / segLen;
    return GeoMath.interpolate(points[i], points[i + 1], f);
  }

  /// Direction of travel at [distanceM], in degrees from north.
  ///
  /// The bearing is measured between points [windowM] before and after the
  /// position rather than from the current segment alone. That smooths the
  /// heading across dense polylines, where single segments can be under a
  /// meter long and point in noisy directions.
  double headingAt(double distanceM, {double windowM = 5}) {
    if (points.length < 2) return 0;
    var from = (distanceM - windowM).clamp(0.0, lengthM);
    var to = (distanceM + windowM).clamp(0.0, lengthM);
    if (to - from < 0.5) {
      // Track shorter than the window: use the whole thing.
      from = 0;
      to = lengthM;
    }
    return GeoMath.initialBearing(positionAt(from), positionAt(to));
  }

  /// Largest change of direction, in degrees `[0, 180]`, between the heading
  /// at [distanceM] and any heading up to [lookaheadM] meters further on.
  ///
  /// Used to slow down before sharp turns.
  double maxTurnAhead(double distanceM, double lookaheadM) {
    if (points.length < 3) return 0;
    final h0 = headingAt(distanceM);
    final end = (distanceM + lookaheadM).clamp(0.0, lengthM);
    var maxDelta = 0.0;
    // Sample every 5 m: cheap, and fine enough to catch a 90 degree corner.
    for (var d = distanceM + 5; d <= end; d += 5) {
      final delta = GeoMath.bearingDelta(h0, headingAt(d));
      if (delta > maxDelta) maxDelta = delta;
    }
    return maxDelta;
  }

  /// Distance along the track of the point closest to [target], searching
  /// only from [fromDistanceM] onward.
  ///
  /// Searching forward keeps waypoint order intact when a route passes the
  /// same place twice (for example an out-and-back route).
  double projectForward(GeoPoint target, {double fromDistanceM = 0}) {
    if (points.length < 2) return 0;
    final start = segmentIndexAt(fromDistanceM);
    var bestDist = double.infinity;
    var bestAlong = fromDistanceM;
    for (var i = start; i < points.length - 1; i++) {
      final a = points[i], b = points[i + 1];
      final f = _closestFraction(a, b, target);
      final along = _cumulative[i] + f * (_cumulative[i + 1] - _cumulative[i]);
      if (along < fromDistanceM) continue;
      final d = GeoMath.distanceM(GeoMath.interpolate(a, b, f), target);
      if (d < bestDist) {
        bestDist = d;
        bestAlong = along;
      }
    }
    return bestAlong;
  }

  /// Fraction along segment [a]-[b] closest to [p], using a local
  /// equirectangular projection (accurate for segments up to a few km).
  static double _closestFraction(GeoPoint a, GeoPoint b, GeoPoint p) {
    final k = _cosLat(a.lat);
    final bx = (b.lng - a.lng) * k, by = b.lat - a.lat;
    final px = (p.lng - a.lng) * k, py = p.lat - a.lat;
    final len2 = bx * bx + by * by;
    if (len2 == 0) return 0;
    return ((px * bx + py * by) / len2).clamp(0.0, 1.0);
  }

  static double _cosLat(double lat) => math.cos(GeoMath.toRadians(lat));
}
