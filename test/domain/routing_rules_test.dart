import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/data/routing/google_directions_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/osrm_routing_engine.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/entities/routed_path.dart';
import 'package:mock_location_simulator/domain/entities/vehicle.dart';
import 'package:mock_location_simulator/domain/routing/route_validator.dart';
import 'package:mock_location_simulator/domain/routing/waypoint_order_optimizer.dart';
import 'package:mock_location_simulator/domain/routing/waypoint_preprocessor.dart';
import 'package:mock_location_simulator/domain/services/routing_engine.dart';

Matcher throwsRouting(RoutingFailureKind kind, {int? waypointIndex}) => throwsA(
  isA<RoutingException>()
      .having((e) => e.kind, 'kind', kind)
      .having((e) => e.waypointIndex, 'waypointIndex', waypointIndex),
);

void main() {
  const a = GeoPoint(-6.2, 106.8);
  final b = GeoMath.destination(a, 90, 2000);
  final c = GeoMath.destination(a, 90, 4000);

  group('WaypointPreprocessor.validate', () {
    test('accepts valid coordinates, including the range limits', () {
      expect(
        () => WaypointPreprocessor.validate(const [
          GeoPoint(-90, -180),
          GeoPoint(90, 180),
          GeoPoint(0, 0),
        ]),
        returnsNormally,
      );
    });

    test('rejects out-of-range latitude and names the waypoint', () {
      expect(
        () => WaypointPreprocessor.validate(const [
          GeoPoint(0, 0),
          GeoPoint(90.5, 10),
        ]),
        throwsRouting(RoutingFailureKind.invalidInput, waypointIndex: 1),
      );
    });

    test('rejects out-of-range longitude', () {
      expect(
        () => WaypointPreprocessor.validate(const [
          GeoPoint(0, -180.1),
          GeoPoint(1, 1),
        ]),
        throwsRouting(RoutingFailureKind.invalidInput, waypointIndex: 0),
      );
    });

    test('rejects NaN and fewer than two waypoints', () {
      expect(
        () => WaypointPreprocessor.validate(const [
          GeoPoint(0, 0),
          GeoPoint(double.nan, 0),
        ]),
        throwsRouting(RoutingFailureKind.invalidInput, waypointIndex: 1),
      );
      expect(
        () => WaypointPreprocessor.validate(const [GeoPoint(0, 0)]),
        throwsRouting(RoutingFailureKind.invalidInput),
      );
    });
  });

  group('WaypointPreprocessor.prepare', () {
    test('merges identical consecutive waypoints and reports it', () {
      final p = WaypointPreprocessor.prepare([a, a, b]);
      expect(p.points, [a, b]);
      expect(p.keptIndex, [0, 2]);
      expect(p.mergedInto, [0, 0, 1]);
      expect(p.notices.single, contains('Waypoint 2'));
    });

    test('merges points under 5 m apart but keeps points 6 m apart', () {
      final near = GeoMath.destination(a, 0, 3);
      final far = GeoMath.destination(a, 0, 6);
      expect(WaypointPreprocessor.prepare([a, near, b]).points, [a, b]);
      expect(WaypointPreprocessor.prepare([a, far, b]).points, [a, far, b]);
    });

    test('keeps a loop whose start and end are the same place', () {
      final p = WaypointPreprocessor.prepare([a, b, a]);
      expect(p.points, [a, b, a]);
      expect(p.notices, isEmpty);
    });

    test('rejects a route where every waypoint is the same place', () {
      expect(
        () => WaypointPreprocessor.prepare([a, a, a]),
        throwsRouting(RoutingFailureKind.invalidInput),
      );
    });
  });

  group('Profile mapping', () {
    test('every vehicle has an explicit routing profile', () {
      expect(
        {for (final v in Vehicles.all) v.id: v.routingProfile},
        {
          'walk': RoutingProfile.foot,
          'bicycle': RoutingProfile.bike,
          'motorcycle': RoutingProfile.car,
          'car': RoutingProfile.car,
        },
      );
    });

    test('every profile maps to an OSRM profile and a Google mode', () {
      expect(OsrmRoutingEngine.profileSegment(RoutingProfile.foot), 'foot');
      expect(OsrmRoutingEngine.profileSegment(RoutingProfile.bike), 'bike');
      expect(OsrmRoutingEngine.profileSegment(RoutingProfile.car), 'driving');
      expect(
        GoogleDirectionsRoutingEngine.travelMode(RoutingProfile.foot),
        'walking',
      );
      expect(
        GoogleDirectionsRoutingEngine.travelMode(RoutingProfile.bike),
        'bicycling',
      );
      expect(
        GoogleDirectionsRoutingEngine.travelMode(RoutingProfile.car),
        'driving',
      );
    });

    test('every vehicle uses its own public OSRM server', () {
      final engine = OsrmRoutingEngine(client: _unusedClient);
      for (final v in Vehicles.all) {
        final uri = engine.buildUri([a, b], v.routingProfile);
        final server = switch (v.id) {
          'walk' => 'routed-foot',
          'bicycle' => 'routed-bike',
          _ => 'routed-car',
        };
        expect(uri.path, startsWith('/$server/route/v1/'), reason: v.id);
      }
    });
  });

  group('RouteValidator', () {
    RoutedPath straight(
      List<GeoPoint> pts, {
      double? durationS,
      double? distanceM,
    }) => RoutedPath(
      points: pts,
      distanceM: distanceM ?? GeoMath.pathLengthM(pts),
      engineDurationS: durationS,
    );

    test('accepts a route that matches its waypoints', () {
      // 4 km at 5 km/h.
      final path = straight([a, b, c], durationS: 4000 / (5 / 3.6));
      expect(
        RouteValidator.check(path, [a, b, c], RoutingProfile.foot),
        isNull,
      );
    });

    test('rejects a polyline that does not start at the first waypoint', () {
      final away = GeoMath.destination(a, 180, 1000);
      final path = straight([away, c]);
      expect(
        RouteValidator.check(path, [a, c], RoutingProfile.car),
        contains('starts'),
      );
    });

    test('rejects a polyline that does not end at the last waypoint', () {
      final path = straight([a, b]);
      expect(
        RouteValidator.check(path, [a, c], RoutingProfile.car),
        contains('ends'),
      );
    });

    test('allows the reported snap distance at the endpoints', () {
      final snapped = GeoMath.destination(a, 180, 300);
      final path = RoutedPath(
        points: [snapped, c],
        distanceM: GeoMath.distanceM(snapped, c),
        snaps: [
          WaypointSnap(waypointIndex: 0, snapped: snapped, distanceM: 300),
        ],
      );
      expect(RouteValidator.check(path, [a, c], RoutingProfile.car), isNull);
      // Without a snap report, 300 m still fits the 500 m default.
      expect(
        RouteValidator.check(straight([snapped, c]), [
          a,
          c,
        ], RoutingProfile.car),
        isNull,
      );
    });

    test('rejects a route that misses an intermediate waypoint', () {
      final detour = GeoMath.destination(b, 0, 2000);
      final path = RoutedPath(
        points: [a, c],
        distanceM: 4000,
        snaps: [WaypointSnap(waypointIndex: 1, snapped: b, distanceM: 10)],
      );
      expect(
        RouteValidator.check(path, [a, detour, c], RoutingProfile.car),
        contains('waypoint 2'),
      );
    });

    test('rejects a walking route at car speed', () {
      // The demo OSRM server answers foot requests with car routes.
      final path = straight([a, c], durationS: 4000 / (57 / 3.6));
      expect(
        RouteValidator.check(path, [a, c], RoutingProfile.foot),
        contains('not plausible'),
      );
      expect(RouteValidator.check(path, [a, c], RoutingProfile.car), isNull);
    });

    test('rejects non-positive values and mismatched geometry', () {
      expect(
        RouteValidator.check(straight([a, c], durationS: 0), [
          a,
          c,
        ], RoutingProfile.car),
        contains('duration'),
      );
      expect(
        RouteValidator.check(straight([a]), [a, c], RoutingProfile.car),
        contains('no geometry'),
      );
      expect(
        RouteValidator.check(straight([a, c], distanceM: 40000), [
          a,
          c,
        ], RoutingProfile.car),
        contains('does not match'),
      );
    });
  });

  group('WaypointOrderOptimizer', () {
    // Stops on a line at these kilometer marks; cost is the gap.
    List<List<double?>> lineCost(List<double> km) => [
      for (final x in km) [for (final y in km) (x - y).abs()],
    ];

    test('finds the best order for a known case and never beats it', () {
      // Start 0, end 50, stops in between given out of order.
      final cost = lineCost([0, 40, 10, 30, 20, 50]);
      final input = WaypointOrderOptimizer.pathCost(
        [
          for (final r in cost) [for (final v in r) v!],
        ],
        [0, 1, 2, 3, 4, 5],
      );
      final result = WaypointOrderOptimizer.optimize(cost);
      expect(result.order, [0, 2, 4, 3, 1, 5]);
      expect(result.cost, 50);
      expect(result.cost, lessThanOrEqualTo(input));
      expect(result.exact, isTrue);
    });

    test('keeps the input order when it is already optimal', () {
      final result = WaypointOrderOptimizer.optimize(lineCost([0, 1, 2, 3]));
      expect(result.order, [0, 1, 2, 3]);
    });

    test('matches brute force on random asymmetric matrices', () {
      final rnd = math.Random(7);
      for (var trial = 0; trial < 20; trial++) {
        final n = 3 + rnd.nextInt(5);
        final cost = [
          for (var i = 0; i < n; i++)
            [for (var j = 0; j < n; j++) i == j ? 0.0 : rnd.nextDouble() * 100],
        ];
        final result = WaypointOrderOptimizer.optimize(cost);
        expect(result.cost, closeTo(_bruteForce(cost), 1e-6));
        expect(result.order.first, 0);
        expect(result.order.last, n - 1);
      }
    });

    test('heuristic for many stops is approximate but never worse', () {
      final rnd = math.Random(3);
      final n = 16;
      final cost = [
        for (var i = 0; i < n; i++)
          [for (var j = 0; j < n; j++) i == j ? 0.0 : rnd.nextDouble() * 100],
      ];
      final identity = List.generate(n, (i) => i);
      final result = WaypointOrderOptimizer.optimize(cost);
      expect(result.exact, isFalse);
      expect(
        result.cost,
        lessThanOrEqualTo(WaypointOrderOptimizer.pathCost(cost, identity)),
      );
      expect(result.order.toSet(), identity.toSet());
    });

    test('avoids unreachable legs', () {
      final cost = <List<double?>>[
        [0, 1, 1, 9],
        [1, 0, null, 1],
        [1, 1, 0, 9],
        [9, 1, 9, 0],
      ];
      expect(WaypointOrderOptimizer.optimize(cost).order, [0, 2, 1, 3]);
    });
  });

  group('GeoMath.distanceToPolylineM', () {
    test('measures the perpendicular distance to a segment', () {
      final off = GeoMath.destination(b, 0, 100);
      expect(GeoMath.distanceToPolylineM(off, [a, c]), closeTo(100, 1));
      expect(GeoMath.distanceToPolylineM(a, [a, c]), closeTo(0, 0.01));
    });
  });
}

double _bruteForce(List<List<double>> c) {
  final n = c.length;
  var best = double.infinity;
  void permute(List<int> rest, List<int> prefix) {
    if (rest.isEmpty) {
      final order = [...prefix, n - 1];
      best = math.min(best, WaypointOrderOptimizer.pathCost(c, order));
      return;
    }
    for (var i = 0; i < rest.length; i++) {
      permute([...rest]..removeAt(i), [...prefix, rest[i]]);
    }
  }

  permute([for (var i = 1; i < n - 1; i++) i], [0]);
  return best;
}

final _unusedClient = MockClient((_) async => http.Response('', 500));
