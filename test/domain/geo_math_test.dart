import 'package:flutter_test/flutter_test.dart';
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';

void main() {
  group('GeoMath.distanceM (Haversine)', () {
    test('is zero for identical points', () {
      const p = GeoPoint(-6.1754, 106.8272);
      expect(GeoMath.distanceM(p, p), 0);
    });

    test('one degree of latitude is about 111.2 km', () {
      final d = GeoMath.distanceM(const GeoPoint(0, 0), const GeoPoint(1, 0));
      expect(d, closeTo(111195, 5));
    });

    test('matches a known city pair (Paris to London ~343.5 km)', () {
      const paris = GeoPoint(48.8566, 2.3522);
      const london = GeoPoint(51.5074, -0.1278);
      expect(GeoMath.distanceM(paris, london) / 1000, closeTo(343.5, 1.0));
    });

    test('is symmetric', () {
      const a = GeoPoint(-6.1754, 106.8272);
      const b = GeoPoint(-6.1950, 106.8230);
      expect(GeoMath.distanceM(a, b), closeTo(GeoMath.distanceM(b, a), 1e-9));
    });

    test('is accurate for meter-scale distances', () {
      final b = GeoMath.destination(const GeoPoint(10, 10), 45, 3);
      expect(GeoMath.distanceM(const GeoPoint(10, 10), b), closeTo(3, 1e-6));
    });
  });

  group('GeoMath.initialBearing', () {
    const origin = GeoPoint(0, 0);

    test('cardinal directions', () {
      expect(
        GeoMath.initialBearing(origin, const GeoPoint(1, 0)),
        closeTo(0, 1e-9),
      );
      expect(
        GeoMath.initialBearing(origin, const GeoPoint(0, 1)),
        closeTo(90, 1e-9),
      );
      expect(
        GeoMath.initialBearing(origin, const GeoPoint(-1, 0)),
        closeTo(180, 1e-9),
      );
      expect(
        GeoMath.initialBearing(origin, const GeoPoint(0, -1)),
        closeTo(270, 1e-9),
      );
    });

    test('north-east at the equator is 45 degrees', () {
      expect(
        GeoMath.initialBearing(origin, const GeoPoint(0.001, 0.001)),
        closeTo(45, 0.01),
      );
    });

    test('returns 0 for identical points', () {
      expect(GeoMath.initialBearing(origin, origin), 0);
    });

    test(
      'initial bearing differs from the reverse bearing on a great circle',
      () {
        const a = GeoPoint(40, -74);
        const b = GeoPoint(51.5, 0);
        final forward = GeoMath.initialBearing(a, b);
        final back = GeoMath.initialBearing(b, a);
        // On a great circle the reverse bearing is not simply forward + 180.
        expect((back - (forward + 180) % 360).abs(), greaterThan(1));
        expect(forward, inInclusiveRange(0, 360));
      },
    );
  });

  group('helpers', () {
    test('normalizeBearing wraps into [0, 360)', () {
      expect(GeoMath.normalizeBearing(-90), 270);
      expect(GeoMath.normalizeBearing(360), 0);
      expect(GeoMath.normalizeBearing(725), 5);
    });

    test('bearingDelta takes the short way round', () {
      expect(GeoMath.bearingDelta(350, 10), closeTo(20, 1e-9));
      expect(GeoMath.bearingDelta(10, 350), closeTo(20, 1e-9));
      expect(GeoMath.bearingDelta(0, 180), closeTo(180, 1e-9));
    });

    test('interpolate returns the ends and the midpoint', () {
      const a = GeoPoint(0, 0), b = GeoPoint(0, 2);
      expect(GeoMath.interpolate(a, b, 0), a);
      expect(GeoMath.interpolate(a, b, 1), b);
      final mid = GeoMath.interpolate(a, b, 0.5);
      expect(mid.lat, closeTo(0, 1e-9));
      expect(mid.lng, closeTo(1, 1e-9));
    });

    test('interpolate follows the great circle on long segments', () {
      // The great circle between two points at 60N bulges toward the pole.
      final mid = GeoMath.interpolate(
        const GeoPoint(60, -30),
        const GeoPoint(60, 30),
        0.5,
      );
      expect(mid.lat, greaterThan(60));
      expect(mid.lng, closeTo(0, 1e-9));
    });

    test('destination then distance round-trips', () {
      const start = GeoPoint(-6.1754, 106.8272);
      final end = GeoMath.destination(start, 123, 1500);
      expect(GeoMath.distanceM(start, end), closeTo(1500, 0.01));
      expect(GeoMath.initialBearing(start, end), closeTo(123, 0.01));
    });

    test('offset moves north and east by the given meters', () {
      const p = GeoPoint(-6.1754, 106.8272);
      final moved = GeoMath.offset(p, 3, 4);
      expect(GeoMath.distanceM(p, moved), closeTo(5, 0.01));
    });

    test('pathLengthM sums segments', () {
      final pts = [
        const GeoPoint(0, 0),
        const GeoPoint(1, 0),
        const GeoPoint(2, 0),
      ];
      expect(GeoMath.pathLengthM(pts), closeTo(2 * 111195, 10));
    });
  });
}
