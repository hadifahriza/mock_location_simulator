import 'package:flutter_test/flutter_test.dart';
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/simulation/polyline_track.dart';

void main() {
  // An "L": 1 km north, then 1 km east.
  const start = GeoPoint(-6.2, 106.8);
  final corner = GeoMath.destination(start, 0, 1000);
  final end = GeoMath.destination(corner, 90, 1000);
  final track = PolylineTrack([start, corner, end]);

  test('length is the sum of segments', () {
    expect(track.lengthM, closeTo(2000, 0.5));
  });

  test('positionAt interpolates within segments', () {
    final p = track.positionAt(500);
    expect(GeoMath.distanceM(start, p), closeTo(500, 0.5));
    final q = track.positionAt(1500);
    expect(GeoMath.distanceM(corner, q), closeTo(500, 0.5));
  });

  test('positionAt clamps outside the track', () {
    expect(track.positionAt(-10), start);
    expect(track.positionAt(99999), end);
  });

  test('headingAt follows each leg', () {
    expect(track.headingAt(300), closeTo(0, 0.5));
    expect(GeoMath.bearingDelta(track.headingAt(1700), 90), lessThan(0.5));
  });

  test('headingAt is smoothed across the corner', () {
    final h = track.headingAt(1000);
    expect(h, greaterThan(20));
    expect(h, lessThan(70));
  });

  test('maxTurnAhead detects the corner only when it is within range', () {
    expect(track.maxTurnAhead(500, 50), lessThan(5));
    expect(track.maxTurnAhead(980, 60), greaterThan(80));
  });

  test('duplicate consecutive points are removed', () {
    final t = PolylineTrack([start, start, corner, corner, end]);
    expect(t.points.length, 3);
    expect(t.lengthM, closeTo(track.lengthM, 1e-6));
  });

  test('a single point is a zero-length track', () {
    final t = PolylineTrack([start]);
    expect(t.lengthM, 0);
    expect(t.positionAt(10), start);
  });

  test('empty input throws', () {
    expect(() => PolylineTrack(const []), throwsArgumentError);
  });

  test('projectForward respects order on an out-and-back route', () {
    final there = GeoMath.destination(start, 90, 1000);
    final outAndBack = PolylineTrack([start, there, start]);
    final mid = GeoMath.destination(start, 90, 500);
    final first = outAndBack.projectForward(mid);
    final second = outAndBack.projectForward(mid, fromDistanceM: first + 1);
    expect(first, closeTo(500, 1));
    expect(second, closeTo(1500, 1));
  });
}
