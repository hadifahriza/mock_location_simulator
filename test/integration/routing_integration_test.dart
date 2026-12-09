/// Live routing tests against the public OSRM servers.
///
/// They are skipped unless `ROUTING_INTEGRATION=1` is set, so normal test
/// runs and CI never depend on the network or load the public servers:
///
/// ```sh
/// ROUTING_INTEGRATION=1 flutter test --tags integration
/// ```
///
/// The whole file sends about 15 requests, spaced out by the app's own
/// one-request-per-second throttle, in line with the FOSSGIS usage policy.
@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/data/routing/fallback_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/routing_engine_chain.dart';
import 'package:mock_location_simulator/domain/entities/app_settings.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/entities/vehicle.dart';

final _skip = Platform.environment['ROUTING_INTEGRATION'] == '1'
    ? null
    : 'Set ROUTING_INTEGRATION=1 to run live routing tests.';

void main() {
  late http.Client client;
  late FallbackRoutingEngine engine;

  setUpAll(() {
    client = http.Client();
    engine = FallbackRoutingEngine(
      engines: buildRoutingChain(const AppSettings(), client),
    );
  });
  tearDownAll(() => client.close());

  // Central Jakarta, from the bundled sample routes.
  const monas = GeoPoint(-6.17540, 106.82270);
  const sarinah = GeoPoint(-6.18740, 106.82300);
  const dukuhAtas = GeoPoint(-6.20090, 106.82290);
  const karet = GeoPoint(-6.20810, 106.82050);
  const bundaranHi = GeoPoint(-6.19500, 106.82300);
  // The centre of the Senayan roundabout, about 110 m from the nearest road.
  const senayanCentre = GeoPoint(-6.22460, 106.80810);

  for (final vehicle in Vehicles.all) {
    test('${vehicle.label}: two points in a city give a road route', () async {
      final path = await engine.route([monas, sarinah], vehicle.routingProfile);
      expect(path.points.length, greaterThan(2));
      expect(path.distanceM, greaterThan(GeoMath.distanceM(monas, sarinah)));
      expect(path.source, startsWith('osrm'));
    }, skip: _skip);
  }

  test(
    'five waypoints give one route that passes near every waypoint',
    () async {
      final stops = [monas, sarinah, bundaranHi, dukuhAtas, karet];
      final path = await engine.route(stops, RoutingProfile.car);
      for (var i = 0; i < stops.length; i++) {
        final snap = path.snapFor(i)!.distanceM;
        expect(
          GeoMath.distanceToPolylineM(stops[i], path.points),
          lessThanOrEqualTo(snap + 30),
          reason: 'waypoint ${i + 1}',
        );
      }
    },
    skip: _skip,
  );

  test(
    'an off-road waypoint is moved to the nearest road and reported',
    () async {
      final path = await engine.route([
        karet,
        senayanCentre,
      ], RoutingProfile.bike);
      final snap = path.snapFor(1)!;
      expect(snap.isNoticeable, isTrue);
      expect(snap.distanceM, inInclusiveRange(50, 500));
      expect(GeoMath.distanceM(path.points.last, snap.snapped), lessThan(30));
    },
    skip: _skip,
  );
}
