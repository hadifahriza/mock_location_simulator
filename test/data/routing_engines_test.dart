import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/data/routing/caching_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/fallback_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/google_directions_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/osrm_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/polyline_codec.dart';
import 'package:mock_location_simulator/data/routing/request_throttle.dart';
import 'package:mock_location_simulator/data/routing/routing_engine_chain.dart';
import 'package:mock_location_simulator/data/routing/straight_line_routing_engine.dart';
import 'package:mock_location_simulator/domain/entities/app_settings.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/entities/routed_path.dart';
import 'package:mock_location_simulator/domain/entities/vehicle.dart';
import 'package:mock_location_simulator/domain/services/routing_engine.dart';

const a = GeoPoint(-6.2, 106.8);
final b = GeoMath.destination(a, 90, 2000);
final c = GeoMath.destination(a, 90, 4000);

/// An engine that answers from a script: each call takes the next entry,
/// which is either a [RoutedPath], a [RoutingException], or a function of
/// the waypoints.
class ScriptedEngine implements RoutingEngine {
  ScriptedEngine(this.id, this.script);

  @override
  final String id;
  final List<Object> script;
  final calls = <List<GeoPoint>>[];

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) async {
    calls.add(waypoints);
    final next = script.length > 1 ? script.removeAt(0) : script.single;
    return switch (next) {
      final RoutedPath p => p,
      final RoutingException e => throw e,
      final RoutedPath Function(List<GeoPoint>) f => f(waypoints),
      _ => throw StateError('bad script entry $next'),
    };
  }
}

class TableEngine extends ScriptedEngine implements DurationTableSource {
  TableEngine(super.id, super.script, this.table);

  final List<List<double?>> table;
  int tableCalls = 0;

  @override
  Future<List<List<double?>>> durationTable(
    List<GeoPoint> points,
    RoutingProfile profile,
  ) async {
    tableCalls++;
    return table;
  }
}

RoutedPath straightThrough(List<GeoPoint> pts) =>
    RoutedPath.fromPoints(pts, source: 'scripted');

const unavailable = RoutingException(
  'HTTP 503',
  kind: RoutingFailureKind.serviceUnavailable,
);

void main() {
  group('FallbackRoutingEngine', () {
    late List<Duration> sleeps;
    FallbackRoutingEngine chain(
      List<RoutingEngine> engines, {
      RetryPolicy policy = const RetryPolicy(),
    }) {
      sleeps = [];
      return FallbackRoutingEngine(
        engines: engines,
        policy: policy,
        sleep: (d) async => sleeps.add(d),
      );
    }

    test('uses the primary engine when it succeeds', () async {
      final primary = ScriptedEngine('p', [straightThrough]);
      final secondary = ScriptedEngine('s', [straightThrough]);
      final path = await chain([primary, secondary])
          .route([a, c], RoutingProfile.car);
      expect(path.points, [a, c]);
      expect(secondary.calls, isEmpty);
    });

    test(
      'retries a failing primary with exponential backoff, then falls back',
      () async {
        final primary = ScriptedEngine('p', [unavailable]);
        final secondary = ScriptedEngine('s', [straightThrough]);
        final path = await chain([primary, secondary])
            .route([a, c], RoutingProfile.car);
        expect(primary.calls, hasLength(3), reason: '1 try + 2 retries');
        expect(sleeps, [
          const Duration(milliseconds: 500),
          const Duration(seconds: 1),
        ]);
        expect(path.source, 'scripted');
        expect(secondary.calls, hasLength(1));
      },
    );

    test('recovers when a retry succeeds', () async {
      final primary = ScriptedEngine('p', [unavailable, straightThrough]);
      final secondary = ScriptedEngine('s', [straightThrough]);
      await chain([primary, secondary]).route([a, c], RoutingProfile.car);
      expect(primary.calls, hasLength(2));
      expect(secondary.calls, isEmpty);
    });

    test('falls back when the primary times out', () async {
      final primary = _HangingEngine();
      final secondary = ScriptedEngine('s', [straightThrough]);
      final path = await chain(
        [primary, secondary],
        policy: const RetryPolicy(
          attemptTimeout: Duration(milliseconds: 100),
          totalTimeout: Duration(seconds: 2),
        ),
      ).route([a, c], RoutingProfile.car);
      expect(path.points, [a, c]);
    }, timeout: const Timeout(Duration(seconds: 5)));

    test(
      'falls back without retrying when the primary finds no route',
      () async {
        final primary = ScriptedEngine('p', [
          const RoutingException('none', kind: RoutingFailureKind.noRoute),
        ]);
        final secondary = ScriptedEngine('s', [straightThrough]);
        await chain([primary, secondary]).route([a, c], RoutingProfile.car);
        expect(primary.calls, hasLength(1));
        expect(sleeps, isEmpty);
        expect(secondary.calls, hasLength(1));
      },
    );

    test('honours Retry-After for rate limits, capped by the policy', () async {
      final primary = ScriptedEngine('p', [
        const RoutingException(
          'busy',
          kind: RoutingFailureKind.rateLimited,
          retryAfter: Duration(seconds: 60),
        ),
        straightThrough,
      ]);
      await chain([primary]).route([a, c], RoutingProfile.car);
      expect(sleeps, [const Duration(seconds: 4)]);
    });

    test('rejects a result that misses the endpoints and tries the next '
        'engine', () async {
      final far = GeoMath.destination(c, 0, 5000);
      final primary = ScriptedEngine('p', [
        RoutedPath.fromPoints([a, far]),
      ]);
      final secondary = ScriptedEngine('s', [straightThrough]);
      final path = await chain([primary, secondary])
          .route([a, c], RoutingProfile.car);
      expect(path.points.last, c);
      expect(primary.calls, hasLength(1), reason: 'invalid results are final');
    });

    test(
      'reports every engine tried when all fail, with the best reason',
      () async {
        final primary = ScriptedEngine('osrm', [
          const RoutingException(
            'No route found.',
            kind: RoutingFailureKind.noRoute,
          ),
        ]);
        final secondary = ScriptedEngine('google', [
          const RoutingException(
            'Could not reach Google.',
            kind: RoutingFailureKind.network,
          ),
        ]);
        await expectLater(
          chain([primary, secondary]).route([a, c], RoutingProfile.bike),
          throwsA(
            isA<RoutingException>()
                .having((e) => e.kind, 'kind', RoutingFailureKind.noRoute)
                .having((e) => e.message, 'message', contains('cycling'))
                .having(
                  (e) => e.message,
                  'message',
                  allOf(
                    contains('OSRM public server'),
                    contains('Google Directions'),
                  ),
                )
                .having((e) => e.attempts, 'attempts', hasLength(4)),
          ),
        );
      },
    );

    test('says "no network" when every engine is offline', () async {
      const offline = RoutingException(
        'offline',
        kind: RoutingFailureKind.network,
      );
      await expectLater(
        chain([
          ScriptedEngine('osrm', [offline]),
        ]).route([a, c], RoutingProfile.car),
        throwsA(
          isA<RoutingException>()
              .having((e) => e.kind, 'kind', RoutingFailureKind.network)
              .having((e) => e.message, 'message', startsWith('No network')),
        ),
      );
    });

    test('rejects invalid coordinates without calling any engine', () async {
      final engine = ScriptedEngine('p', [straightThrough]);
      await expectLater(
        chain([engine])
            .route([a, const GeoPoint(-6.2, 200)], RoutingProfile.car),
        throwsA(
          isA<RoutingException>()
              .having((e) => e.kind, 'kind', RoutingFailureKind.invalidInput)
              .having((e) => e.waypointIndex, 'waypointIndex', 1),
        ),
      );
      expect(engine.calls, isEmpty);
    });

    test('merges duplicate waypoints and maps snaps back to every '
        'original waypoint', () async {
      final snappedB = GeoMath.destination(b, 0, 40);
      final engine = ScriptedEngine('p', [
        (List<GeoPoint> pts) => RoutedPath(
          points: [a, snappedB, c],
          distanceM: GeoMath.pathLengthM([a, snappedB, c]),
          snaps: [
            WaypointSnap(waypointIndex: 0, snapped: a, distanceM: 0),
            WaypointSnap(waypointIndex: 1, snapped: snappedB, distanceM: 40),
            WaypointSnap(waypointIndex: 2, snapped: c, distanceM: 0),
          ],
        ),
      ]);
      final path = await chain([engine])
          .route([a, b, b, c], RoutingProfile.car);
      expect(engine.calls.single, [a, b, c]);
      expect(path.snaps.map((s) => s.waypointIndex), [0, 1, 2, 3]);
      expect(path.snapFor(2)!.distanceM, closeTo(40, 0.5));
      expect(path.notices.single, contains('Waypoint 3'));
    });

    test(
      'optimises the order with the travel-time table and reports it',
      () async {
        // Stops given as start, far, near, end along one street.
        final near = GeoMath.destination(a, 90, 1000);
        final far = GeoMath.destination(a, 90, 3000);
        final end = GeoMath.destination(a, 90, 4000);
        final pts = [a, far, near, end];
        // Durations proportional to distance along the street.
        final km = [0.0, 3, 1, 4];
        final engine = TableEngine(
          'osrm',
          [straightThrough],
          [
            for (final x in km) [for (final y in km) (x - y).abs() * 100],
          ],
        );
        final fallback = chain([engine]);
        final plain = await fallback.route(pts, RoutingProfile.car);
        final optimised = await fallback.route(
          pts,
          RoutingProfile.car,
          options: const RouteOptions(optimizeOrder: true),
        );
        expect(engine.tableCalls, 1);
        expect(optimised.waypointOrder, [0, 2, 1, 3]);
        expect(engine.calls.last, [a, near, far, end]);
        expect(optimised.distanceM, lessThanOrEqualTo(plain.distanceM));
        expect(optimised.distanceM, closeTo(4000, 5));
        expect(plain.waypointOrder, isNull);
      },
    );

    test('optimises with straight-line distances when no table exists, '
        'and never returns a longer route', () async {
      final near = GeoMath.destination(a, 90, 1000);
      final far = GeoMath.destination(a, 90, 3000);
      final end = GeoMath.destination(a, 90, 4000);
      final fallback = chain([const StraightLineRoutingEngine()]);
      final pts = [a, far, near, end];
      final plain = await fallback.route(pts, RoutingProfile.car);
      final optimised = await fallback.route(
        pts,
        RoutingProfile.car,
        options: const RouteOptions(optimizeOrder: true),
      );
      expect(optimised.distanceM, lessThan(plain.distanceM));
      expect(optimised.waypointOrder, [0, 2, 1, 3]);
    });

    test('warns that optimisation is approximate above 10 stops', () async {
      final pts = [
        for (var i = 0; i < 13; i++) GeoMath.destination(a, 90, i * 500.0),
      ];
      final path = await chain([const StraightLineRoutingEngine()]).route(
        pts,
        RoutingProfile.car,
        options: const RouteOptions(optimizeOrder: true),
      );
      expect(path.notices.join(), contains('approximate'));
    });
  });

  group('OsrmRoutingEngine', () {
    String okBody(List<GeoPoint> pts, {List<double>? snaps}) => jsonEncode({
      'code': 'Ok',
      'routes': [
        {
          'geometry': PolylineCodec.encode(pts, precision: 6),
          'distance': GeoMath.pathLengthM(pts),
          'duration': GeoMath.pathLengthM(pts) / 10,
        },
      ],
      'waypoints': [
        for (var i = 0; i < pts.length; i++)
          {
            'location': [pts[i].lng, pts[i].lat],
            'distance': snaps?[i] ?? 0,
          },
      ],
    });

    OsrmRoutingEngine engine(Future<http.Response> Function(http.Request) h) =>
        OsrmRoutingEngine(
          client: MockClient(h),
          throttle: RequestThrottle.none,
        );

    test('allows U-turns at stops and sends snap radii', () {
      final uri = engine((_) async => http.Response('', 500))
          .buildUri([a, b, c], RoutingProfile.car);
      expect(uri.queryParameters['continue_straight'], 'false');
      expect(uri.queryParameters['radiuses'], '50;50;50');
    });

    test('reports snap distances per waypoint', () async {
      final path = await engine(
        (_) async => http.Response(okBody([a, c], snaps: [3, 52.5]), 200),
      ).route([a, c], RoutingProfile.car);
      expect(path.snaps.map((s) => s.distanceM), [3, 52.5]);
      expect(path.snaps.last.isNoticeable, isTrue);
    });

    test('widens the snap radius only for the waypoint OSRM cannot place, '
        'then succeeds', () async {
      final radii = <String>[];
      final path = await engine((req) async {
        radii.add(req.url.queryParameters['radiuses']!);
        if (radii.length == 1) {
          return http.Response(
            '{"code":"NoSegment","message":"Could not find a matching segment for coordinate 1"}',
            400,
          );
        }
        return http.Response(okBody([a, c], snaps: [0, 120]), 200);
      }).route([a, c], RoutingProfile.foot);
      expect(radii, ['50;50', '50;200']);
      expect(path.snaps.last.distanceM, 120);
    });

    test('reports an unreachable waypoint after the largest radius', () async {
      final radii = <String>[];
      await expectLater(
        engine((req) async {
          radii.add(req.url.queryParameters['radiuses']!);
          return http.Response(
            '{"code":"NoSegment","message":"Could not find a matching segment for coordinate 0"}',
            400,
          );
        }).route([a, c], RoutingProfile.bike),
        throwsA(
          isA<RoutingException>()
              .having(
                (e) => e.kind,
                'kind',
                RoutingFailureKind.waypointUnreachable,
              )
              .having((e) => e.waypointIndex, 'waypointIndex', 0)
              .having((e) => e.message, 'message', contains('500 m')),
        ),
      );
      expect(radii, ['50;50', '200;50', '500;50']);
    });

    test('classifies HTTP and network failures', () async {
      Future<RoutingFailureKind> kindOf(
        Future<http.Response> Function(http.Request) h,
      ) async {
        try {
          await engine(h).route([a, c], RoutingProfile.car);
        } on RoutingException catch (e) {
          return e.kind;
        }
        fail('expected a RoutingException');
      }

      expect(
        await kindOf(
          (_) async => http.Response('<html>Bad Gateway</html>', 502),
        ),
        RoutingFailureKind.serviceUnavailable,
      );
      expect(
        await kindOf(
          (_) async => http.Response('', 429, headers: {'retry-after': '7'}),
        ),
        RoutingFailureKind.rateLimited,
      );
      expect(
        await kindOf((_) async => throw http.ClientException('offline')),
        RoutingFailureKind.network,
      );
      expect(
        await kindOf((_) async => throw TimeoutException('slow')),
        RoutingFailureKind.timeout,
      );
      expect(
        await kindOf(
          (_) async => http.Response('{"code":"InvalidValue"}', 400),
        ),
        RoutingFailureKind.invalidInput,
      );
    });

    test('reads the travel-time table', () async {
      final table = await engine((req) async {
        expect(req.url.path, contains('/table/v1/'));
        return http.Response('{"code":"Ok","durations":[[0,5],[6,null]]}', 200);
      }).durationTable([a, c], RoutingProfile.car);
      expect(table, [
        [0, 5],
        [6, null],
      ]);
    });
  });

  group('GoogleDirectionsRoutingEngine', () {
    /// Answers like Google: one leg per pair of consecutive stops, each a
    /// straight polyline, with start and end locations.
    Future<http.Response> fakeGoogle(http.Request req) async {
      final q = req.url.queryParameters;
      GeoPoint parse(String s) {
        final p = s.split(',').map(double.parse).toList();
        return GeoPoint(p[0], p[1]);
      }

      final stops = [
        parse(q['origin']!),
        if (q['waypoints'] != null) ...q['waypoints']!.split('|').map(parse),
        parse(q['destination']!),
      ];
      Map<String, double> loc(GeoPoint p) => {'lat': p.lat, 'lng': p.lng};
      return http.Response(
        jsonEncode({
          'status': 'OK',
          'routes': [
            {
              'legs': [
                for (var i = 1; i < stops.length; i++)
                  {
                    'distance': {
                      'value': GeoMath.distanceM(stops[i - 1], stops[i]),
                    },
                    'duration': {'value': 60},
                    'start_location': loc(stops[i - 1]),
                    'end_location': loc(stops[i]),
                    'steps': [
                      {
                        'polyline': {
                          'points': PolylineCodec.encode([
                            stops[i - 1],
                            stops[i],
                          ]),
                        },
                      },
                    ],
                  },
              ],
            },
          ],
        }),
        200,
      );
    }

    test('sends stopovers, not via points', () {
      final uri = GoogleDirectionsRoutingEngine(
        client: MockClient(fakeGoogle),
        apiKey: 'k',
      ).buildUri([a, b, c], RoutingProfile.car);
      expect(uri.queryParameters['waypoints'], isNot(contains('via:')));
    });

    test('splits more than 27 points into segments and joins them without '
        'duplicate junction points', () async {
      var requests = 0;
      final pts = [
        for (var i = 0; i < 30; i++) GeoMath.destination(a, 90, i * 300.0),
      ];
      final path = await GoogleDirectionsRoutingEngine(
        client: MockClient((r) {
          requests++;
          return fakeGoogle(r);
        }),
        apiKey: 'k',
      ).route(pts, RoutingProfile.car);
      expect(requests, 2);
      expect(path.points, hasLength(30));
      expect(
        path.snaps.map((s) => s.waypointIndex),
        List.generate(30, (i) => i),
      );
      expect(path.distanceM, closeTo(29 * 300, 1));
    });

    test('maps ZERO_RESULTS for cycling to noRoute', () async {
      await expectLater(
        GoogleDirectionsRoutingEngine(
          client: MockClient(
            (_) async => http.Response('{"status":"ZERO_RESULTS"}', 200),
          ),
          apiKey: 'k',
        ).route([a, c], RoutingProfile.bike),
        throwsA(
          isA<RoutingException>()
              .having((e) => e.kind, 'kind', RoutingFailureKind.noRoute)
              .having((e) => e.message, 'message', contains('cycling')),
        ),
      );
    });

    test('without a key it fails as a configuration problem', () async {
      await expectLater(
        GoogleDirectionsRoutingEngine(
          client: MockClient(fakeGoogle),
          apiKey: ' ',
        ).route([a, c], RoutingProfile.car),
        throwsA(
          isA<RoutingException>().having(
            (e) => e.kind,
            'kind',
            RoutingFailureKind.configuration,
          ),
        ),
      );
    });
  });

  group('CachingRoutingEngine', () {
    test('keys include the options and never cache errors', () async {
      final inner = ScriptedEngine('fake', [unavailable, straightThrough]);
      final cache = CachingRoutingEngine(
        inner: inner,
        store: MemoryRoutingCacheStore(),
      );
      expect(
        cache.keyFor([a, c], RoutingProfile.car),
        isNot(
          cache.keyFor(
            [a, c],
            RoutingProfile.car,
            const RouteOptions(optimizeOrder: true),
          ),
        ),
      );
      await expectLater(
        cache.route([a, c], RoutingProfile.car),
        throwsA(isA<RoutingException>()),
      );
      await cache.route([a, c], RoutingProfile.car);
      final hit = await cache.route([a, c], RoutingProfile.car);
      expect(inner.calls, hasLength(2), reason: 'the error was not cached');
      expect(hit.source, startsWith('cache:'));
    });

    test('round-trips snaps, order and notices', () async {
      final inner = ScriptedEngine('fake', [
        RoutedPath(
          points: [a, c],
          distanceM: 4000,
          snaps: [WaypointSnap(waypointIndex: 1, snapped: c, distanceM: 30)],
          waypointOrder: const [0, 1],
          notices: const ['note'],
        ),
      ]);
      final cache = CachingRoutingEngine(
        inner: inner,
        store: MemoryRoutingCacheStore(),
      );
      await cache.route([a, c], RoutingProfile.car);
      final hit = await cache.route([a, c], RoutingProfile.car);
      expect(hit.snapFor(1)!.distanceM, 30);
      expect(hit.waypointOrder, [0, 1]);
      expect(hit.notices, ['note']);
    });
  });

  group('buildRoutingChain', () {
    final client = MockClient((_) async => http.Response('', 500));
    List<String> ids(AppSettings s) =>
        buildRoutingChain(s, client).map((e) => e.id).toList();

    test('OSRM first, Google only with a key', () {
      expect(ids(const AppSettings()), ['osrm']);
      expect(ids(const AppSettings(googleApiKey: 'k')), ['osrm', 'google']);
      expect(ids(const AppSettings(osrmBaseUrl: 'http://my:5000/')), [
        'osrm:http://my:5000',
        'osrm',
      ]);
    });

    test('Google selected goes first, then OSRM', () {
      expect(
        ids(
          const AppSettings(
            routingEngine: RoutingEngineType.google,
            googleApiKey: 'k',
          ),
        ),
        ['google', 'osrm'],
      );
    });

    test('straight lines are never a silent fallback', () {
      expect(
        ids(const AppSettings(routingEngine: RoutingEngineType.straightLine)),
        ['straight'],
      );
      expect(ids(const AppSettings()), isNot(contains('straight')));
    });
  });
}

class _HangingEngine implements RoutingEngine {
  @override
  String get id => 'hang';

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) => Completer<RoutedPath>().future;
}
