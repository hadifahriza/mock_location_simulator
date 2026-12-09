import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

import '../../core/geo/geo_math.dart';
import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';
import 'http_failures.dart';
import 'polyline_codec.dart';
import 'request_throttle.dart';

/// Routing through an OSRM server (Open Source Routing Machine).
///
/// By default it uses the free FOSSGIS instances at routing.openstreetmap.de,
/// which run one server per profile (`routed-car`, `routed-bike`,
/// `routed-foot`). The well-known router.project-osrm.org demo only has a car
/// profile, so it is not the default. Pass `baseUrl` to use a self-hosted
/// server instead; the profile is then sent in the URL path. A self-hosted
/// `osrm-routed` serves one profile only, whatever the path says, so results
/// are checked by `RouteValidator`, and a walking request answered at car
/// speed is rejected.
///
/// Each waypoint is snapped to the road network within [snapRadiiM]: first
/// 50 m, then 200 m, then 500 m for any waypoint OSRM cannot place. The snap
/// distance of every waypoint is reported in [RoutedPath.snaps].
///
/// Public servers are rate limited and meant for light use: requests go
/// through [RequestThrottle.publicOsrm] and results are cached by
/// `CachingRoutingEngine`.
class OsrmRoutingEngine implements RoutingEngine, DurationTableSource {
  /// Creates an engine. An empty `baseUrl` selects the public servers.
  OsrmRoutingEngine({
    required this._client,
    String baseUrl = '',
    this.requestTimeout = const Duration(seconds: 10),
    this.snapRadiiM = const [50, 200, 500],
    RequestThrottle? throttle,
  }) : _baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
       _throttle =
           throttle ??
           (baseUrl.trim().isEmpty
               ? RequestThrottle.publicOsrm
               : RequestThrottle.none);

  final http.Client _client;
  final String _baseUrl;
  final RequestThrottle _throttle;

  /// Time limit for one HTTP request.
  final Duration requestTimeout;

  /// Snap radii tried in turn for a waypoint OSRM cannot place, in meters.
  final List<double> snapRadiiM;

  /// Identifies the app to the public servers, as their usage policy asks.
  static const userAgent = 'MockLocationSimulator/0.1';

  static final _noSegmentIndex = RegExp(r'coordinate (\d+)');

  @override
  String get id => _baseUrl.isEmpty ? 'osrm' : 'osrm:$_baseUrl';

  String get _name =>
      _baseUrl.isEmpty ? 'The public OSRM server' : 'The OSRM server';

  /// The OSRM profile path segment for [profile]. Motorcycles use the car
  /// profile: no supported OSRM server has a motorcycle profile.
  static String profileSegment(RoutingProfile profile) => switch (profile) {
    RoutingProfile.foot => 'foot',
    RoutingProfile.bike => 'bike',
    RoutingProfile.car => 'driving',
  };

  String _servicePrefix(String service, RoutingProfile profile) {
    if (_baseUrl.isEmpty) {
      final server = switch (profile) {
        RoutingProfile.foot => 'routed-foot',
        RoutingProfile.bike => 'routed-bike',
        RoutingProfile.car => 'routed-car',
      };
      // The FOSSGIS servers ignore the profile segment; "driving" is the
      // conventional placeholder.
      return 'https://routing.openstreetmap.de/$server/$service/v1/driving';
    }
    return '$_baseUrl/$service/v1/${profileSegment(profile)}';
  }

  /// OSRM expects `lng,lat` order.
  static String _coords(List<GeoPoint> points) => points
      .map((p) => '${p.lng.toStringAsFixed(6)},${p.lat.toStringAsFixed(6)}')
      .join(';');

  /// Builds the route request URL. Exposed for tests.
  ///
  /// [radiiM] gives one snap radius per waypoint; omitted, every waypoint
  /// uses the first entry of [snapRadiiM]. `continue_straight=false` lets
  /// the route turn around at a waypoint instead of circling the block,
  /// which matches how reference map apps treat stops.
  Uri buildUri(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    List<double>? radiiM,
  }) {
    final radii = radiiM ?? List.filled(waypoints.length, snapRadiiM.first);
    final radiuses = radii.map((r) => r.round().toString()).join(';');
    return Uri.parse(
      '${_servicePrefix('route', profile)}/${_coords(waypoints)}'
      '?overview=full&geometries=polyline6&steps=false'
      '&continue_straight=false&radiuses=$radiuses',
    );
  }

  Future<(http.Response, Map<String, dynamic>?)> _get(Uri uri) async {
    await _throttle.acquire();
    developer.log('GET $uri', name: 'routing.osrm');
    final http.Response res;
    try {
      res = await _client
          .get(uri, headers: {'User-Agent': userAgent})
          .timeout(requestTimeout);
    } catch (e) {
      developer.log('GET failed: $e', name: 'routing.osrm');
      throw transportFailure(_name, e);
    }
    developer.log(
      'HTTP ${res.statusCode}: ${truncateForLog(res.body)}',
      name: 'routing.osrm',
    );
    Map<String, dynamic>? body;
    try {
      body = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      body = null;
    }
    // OSRM sends 400 with a JSON code for routing errors; only treat the
    // status as the failure when there is no JSON code to explain it.
    if (body == null || body['code'] == null) {
      throw httpStatusFailure(_name, res) ??
          RoutingException(
            '$_name returned an invalid response (HTTP ${res.statusCode}).',
            kind: RoutingFailureKind.invalidResponse,
          );
    }
    if (res.statusCode == 429) throw httpStatusFailure(_name, res)!;
    return (res, body);
  }

  /// Computes the route. See [RoutingEngine.route].
  ///
  /// Failure modes: [RoutingFailureKind.waypointUnreachable] when a waypoint
  /// is farther than the last entry of [snapRadiiM] from any road for
  /// [profile]; [RoutingFailureKind.noRoute] when no road connects the
  /// waypoints; transport and server errors as their own kinds.
  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) async {
    final level = List<int>.filled(waypoints.length, 0);
    while (true) {
      final radii = [for (final l in level) snapRadiiM[l]];
      final (_, body) = await _get(buildUri(waypoints, profile, radiiM: radii));
      final code = body!['code'];
      if (code == 'Ok') return _parseRoute(body, waypoints);

      final message = body['message'] as String? ?? code.toString();
      if (code == 'NoSegment') {
        final match = _noSegmentIndex.firstMatch(message);
        final i = match == null ? null : int.tryParse(match.group(1)!);
        if (i != null && i >= 0 && i < waypoints.length) {
          if (level[i] < snapRadiiM.length - 1) {
            level[i]++;
            continue;
          }
          throw RoutingException(
            'Waypoint ${i + 1} is more than ${snapRadiiM.last.round()} m '
            'from any road usable for ${profile.travelModeLabel}.',
            kind: RoutingFailureKind.waypointUnreachable,
            waypointIndex: i,
          );
        }
        // Unknown index: widen every radius that can still grow.
        if (level.every((l) => l == snapRadiiM.length - 1)) {
          throw RoutingException(
            'A waypoint is more than ${snapRadiiM.last.round()} m from any '
            'road usable for ${profile.travelModeLabel}.',
            kind: RoutingFailureKind.waypointUnreachable,
          );
        }
        for (var j = 0; j < level.length; j++) {
          if (level[j] < snapRadiiM.length - 1) level[j]++;
        }
        continue;
      }
      throw switch (code) {
        'NoRoute' => RoutingException(
          'No route found between these waypoints for '
          '${profile.travelModeLabel}.',
          kind: RoutingFailureKind.noRoute,
        ),
        'InvalidValue' || 'InvalidQuery' || 'InvalidUrl' => RoutingException(
          '$_name rejected the coordinates: $message',
          kind: RoutingFailureKind.invalidInput,
        ),
        'TooBig' => RoutingException(
          '$_name does not accept this many waypoints.',
          kind: RoutingFailureKind.invalidInput,
        ),
        'InvalidService' ||
        'InvalidVersion' ||
        'InvalidOptions' => RoutingException(
          '$_name does not support this request: $message',
          kind: RoutingFailureKind.configuration,
        ),
        _ => RoutingException(
          '$_name failed: $message',
          kind: RoutingFailureKind.serviceUnavailable,
        ),
      };
    }
  }

  RoutedPath _parseRoute(Map<String, dynamic> body, List<GeoPoint> waypoints) {
    try {
      final route = (body['routes'] as List).first as Map<String, dynamic>;
      final points = PolylineCodec.decode(
        route['geometry'] as String,
        precision: 6,
      );
      final snaps = <WaypointSnap>[];
      final wps = body['waypoints'] as List? ?? const [];
      for (var i = 0; i < wps.length && i < waypoints.length; i++) {
        final w = wps[i] as Map<String, dynamic>;
        final loc = w['location'] as List;
        final snapped = GeoPoint(
          (loc[1] as num).toDouble(),
          (loc[0] as num).toDouble(),
        );
        snaps.add(
          WaypointSnap(
            waypointIndex: i,
            snapped: snapped,
            distanceM:
                (w['distance'] as num?)?.toDouble() ??
                GeoMath.distanceM(waypoints[i], snapped),
          ),
        );
      }
      return RoutedPath(
        points: points,
        distanceM: (route['distance'] as num).toDouble(),
        engineDurationS: (route['duration'] as num?)?.toDouble(),
        source: 'osrm',
        snaps: snaps,
      );
    } on RoutingException {
      rethrow;
    } catch (e) {
      throw RoutingException(
        '$_name returned a route that could not be read.',
        kind: RoutingFailureKind.invalidResponse,
        cause: e,
      );
    }
  }

  /// Travel-time matrix from the OSRM `table` service. See
  /// [DurationTableSource.durationTable].
  @override
  Future<List<List<double?>>> durationTable(
    List<GeoPoint> points,
    RoutingProfile profile,
  ) async {
    final uri = Uri.parse(
      '${_servicePrefix('table', profile)}/${_coords(points)}'
      '?annotations=duration',
    );
    final (_, body) = await _get(uri);
    if (body!['code'] != 'Ok') {
      throw RoutingException(
        '$_name could not compute travel times: ${body['message'] ?? body['code']}',
        kind: RoutingFailureKind.serviceUnavailable,
      );
    }
    try {
      return [
        for (final row in body['durations'] as List)
          [for (final v in row as List) (v as num?)?.toDouble()],
      ];
    } catch (e) {
      throw RoutingException(
        '$_name returned an unreadable travel-time table.',
        kind: RoutingFailureKind.invalidResponse,
        cause: e,
      );
    }
  }
}
