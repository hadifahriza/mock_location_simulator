import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mock_location_simulator/data/io/route_codecs.dart';
import 'package:mock_location_simulator/data/routing/caching_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/osrm_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/polyline_codec.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/entities/routed_path.dart';
import 'package:mock_location_simulator/domain/entities/sim_route.dart';
import 'package:mock_location_simulator/domain/entities/vehicle.dart';
import 'package:mock_location_simulator/domain/entities/waypoint.dart';
import 'package:mock_location_simulator/domain/services/routing_engine.dart';

SimRoute sampleRoute({List<GeoPoint>? geometry}) => SimRoute(
  id: 'r1',
  name: 'Test & <route>',
  vehicleId: 'bicycle',
  createdAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
  geometry: geometry,
  waypoints: const [
    Waypoint(id: 'w1', name: 'Start', lat: -6.1754, lng: 106.8272),
    Waypoint(
      id: 'w2',
      name: 'Middle',
      lat: -6.18,
      lng: 106.825,
      pauseSeconds: 45,
    ),
    Waypoint(id: 'w3', name: 'End', lat: -6.195, lng: 106.823),
  ],
);

void main() {
  group('PolylineCodec', () {
    test('decodes the reference example from the Google docs', () {
      final pts = PolylineCodec.decode('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
      expect(pts, hasLength(3));
      expect(pts[0].lat, closeTo(38.5, 1e-9));
      expect(pts[0].lng, closeTo(-120.2, 1e-9));
      expect(pts[2].lat, closeTo(43.252, 1e-9));
      expect(pts[2].lng, closeTo(-126.453, 1e-9));
    });

    test('round-trips at precision 6', () {
      const pts = [
        GeoPoint(-6.175412, 106.827213),
        GeoPoint(-6.195001, 106.822999),
      ];
      final back = PolylineCodec.decode(
        PolylineCodec.encode(pts, precision: 6),
        precision: 6,
      );
      for (var i = 0; i < pts.length; i++) {
        expect(back[i].lat, closeTo(pts[i].lat, 1e-6));
        expect(back[i].lng, closeTo(pts[i].lng, 1e-6));
      }
    });
  });

  group('RouteJsonCodec', () {
    test('round-trips a route with a new id', () {
      final r = sampleRoute(geometry: const [GeoPoint(1, 2), GeoPoint(3, 4)]);
      final back = RouteJsonCodec.decode(RouteJsonCodec.encode(r));
      expect(back.id, isNot(r.id));
      expect(back.name, r.name);
      expect(back.vehicleId, 'bicycle');
      expect(back.waypoints.map((w) => w.pauseSeconds), [0, 45, 0]);
      expect(back.geometry, r.geometry);
    });

    test('rejects invalid input with a readable message', () {
      expect(
        () => RouteJsonCodec.decode('nope'),
        throwsA(isA<RouteFormatException>()),
      );
      expect(
        () => RouteJsonCodec.decode(
          '{"waypoints": [{"id":"a","lat":1,"lng":2}]}',
        ),
        throwsA(isA<RouteFormatException>()),
      );
    });
  });

  group('GpxCodec', () {
    test('round-trips waypoints, pauses, vehicle and name', () {
      final r = sampleRoute();
      final gpx = GpxCodec.encode(r);
      expect(gpx, contains('<rtept'));
      final back = GpxCodec.decode(gpx);
      expect(back.name, r.name);
      expect(back.vehicleId, 'bicycle');
      expect(back.waypoints.map((w) => w.name), ['Start', 'Middle', 'End']);
      expect(back.waypoints[1].pauseSeconds, 45);
      expect(back.waypoints[0].lat, closeTo(-6.1754, 1e-7));
      expect(back.geometry, isNull);
    });

    test('keeps a track as fixed geometry', () {
      final gpx = GpxCodec.encode(
        sampleRoute(),
        geometry: const [
          GeoPoint(-6.1754, 106.8272),
          GeoPoint(-6.18, 106.825),
          GeoPoint(-6.195, 106.823),
        ],
      );
      expect(GpxCodec.decode(gpx).geometry, hasLength(3));
    });

    test('imports a track-only file', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
  <trk><name>Run</name><trkseg>
    <trkpt lat="1" lon="2"/><trkpt lat="1.001" lon="2"/><trkpt lat="1.002" lon="2.001"/>
  </trkseg></trk>
</gpx>''';
      final r = GpxCodec.decode(gpx);
      expect(r.name, 'Run');
      expect(r.geometry, hasLength(3));
      expect(r.waypoints, hasLength(2));
      expect(r.vehicleId, 'car');
    });

    test('Xcode export has strictly increasing timestamps and pauses', () {
      final r = sampleRoute();
      final xml = GpxCodec.encodeForXcode(
        r,
        r.waypoints.map((w) => w.point).toList(),
        startTime: DateTime.utc(2026),
      );
      final times = RegExp(r'<time>([^<]+)</time>')
          .allMatches(xml)
          .map((m) => DateTime.parse(m.group(1)!))
          .toList();
      expect(times.length, greaterThan(10));
      for (var i = 1; i < times.length; i++) {
        expect(times[i].isAfter(times[i - 1]), isTrue);
      }
      // The 45 s pause shows up as a 45 s gap somewhere.
      final gaps = [
        for (var i = 1; i < times.length; i++)
          times[i].difference(times[i - 1]),
      ];
      expect(gaps, contains(const Duration(seconds: 45)));
    });

    test('rejects non-GPX input', () {
      expect(
        () => GpxCodec.decode('<kml/>'),
        throwsA(isA<RouteFormatException>()),
      );
      expect(
        () => GpxCodec.decode('not xml <'),
        throwsA(isA<RouteFormatException>()),
      );
    });
  });

  group('OsrmRoutingEngine', () {
    test('uses the per-profile public servers in lng,lat order', () {
      final engine = OsrmRoutingEngine(
        client: MockClient((_) async => http.Response('', 500)),
      );
      final uri = engine.buildUri(const [
        GeoPoint(-6.1, 106.8),
        GeoPoint(-6.2, 106.9),
      ], RoutingProfile.foot);
      expect(uri.host, 'routing.openstreetmap.de');
      expect(
        uri.path,
        contains(
          '/routed-foot/route/v1/driving/106.800000,-6.100000;106.900000,-6.200000',
        ),
      );
      expect(uri.queryParameters['geometries'], 'polyline6');
    });

    test('parses a successful response', () async {
      final geometry = PolylineCodec.encode(const [
        GeoPoint(-6.1, 106.8),
        GeoPoint(-6.2, 106.9),
      ], precision: 6);
      final engine = OsrmRoutingEngine(
        client: MockClient(
          (_) async => http.Response(
            '{"code":"Ok","routes":[{"geometry":"$geometry","distance":1234.5,"duration":99}]}',
            200,
          ),
        ),
      );
      final path = await engine.route(const [
        GeoPoint(-6.1, 106.8),
        GeoPoint(-6.2, 106.9),
      ], RoutingProfile.car);
      expect(path.points, hasLength(2));
      expect(path.distanceM, 1234.5);
    });

    test('maps NoRoute to a readable RoutingException', () async {
      final engine = OsrmRoutingEngine(
        client: MockClient(
          (_) async => http.Response('{"code":"NoRoute"}', 400),
        ),
      );
      expect(
        engine.route(const [
          GeoPoint(0, 0),
          GeoPoint(1, 1),
        ], RoutingProfile.car),
        throwsA(
          isA<RoutingException>().having(
            (e) => e.message,
            'message',
            contains('No route'),
          ),
        ),
      );
    });
  });

  group('CachingRoutingEngine', () {
    test('serves repeat requests from the cache', () async {
      var calls = 0;
      final inner = _CountingEngine(() => calls++);
      final engine = CachingRoutingEngine(
        inner: inner,
        store: MemoryRoutingCacheStore(),
      );
      const pts = [GeoPoint(1, 2), GeoPoint(3, 4)];
      await engine.route(pts, RoutingProfile.car);
      final second = await engine.route(pts, RoutingProfile.car);
      expect(calls, 1);
      expect(second.source, 'cache:fake');
      await engine.route(pts, RoutingProfile.foot);
      expect(calls, 2, reason: 'a different profile is a different route');
    });

    test('expires entries after the TTL', () async {
      var calls = 0;
      var now = DateTime.utc(2026);
      final engine = CachingRoutingEngine(
        inner: _CountingEngine(() => calls++),
        store: MemoryRoutingCacheStore(),
        ttl: const Duration(days: 1),
        clock: () => now,
      );
      const pts = [GeoPoint(1, 2), GeoPoint(3, 4)];
      await engine.route(pts, RoutingProfile.car);
      now = now.add(const Duration(days: 2));
      await engine.route(pts, RoutingProfile.car);
      expect(calls, 2);
    });
  });
}

class _CountingEngine implements RoutingEngine {
  _CountingEngine(this.onCall);

  final void Function() onCall;

  @override
  String get id => 'fake';

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) async {
    onCall();
    return RoutedPath.fromPoints(waypoints, source: 'fake');
  }
}
