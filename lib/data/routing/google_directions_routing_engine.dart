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

/// Routing through the Google Directions API.
///
/// Requires an API key with the Directions API enabled and billing set up.
/// The key is read from the app settings, sent only to maps.googleapis.com,
/// and never written to logs.
///
/// Waypoints are sent as stopovers, so each one is its own leg: Google
/// reports where it placed each stop, and the route may turn around at a
/// stop. Routes with more than [maxPointsPerRequest] points are requested in
/// segments that share their end points and are joined into one path.
class GoogleDirectionsRoutingEngine implements RoutingEngine {
  /// Creates an engine that authenticates with `apiKey`.
  GoogleDirectionsRoutingEngine({
    required this._client,
    required String apiKey,
    this.requestTimeout = const Duration(seconds: 10),
  }) : _apiKey = apiKey.trim();

  final http.Client _client;
  final String _apiKey;

  /// Time limit for one HTTP request.
  final Duration requestTimeout;

  /// Google allows up to 25 intermediate waypoints per request, plus the
  /// origin and destination.
  static const maxPointsPerRequest = 27;

  static const _name = 'Google Directions';

  @override
  String get id => 'google';

  /// The Directions API travel mode for [profile]. Motorcycles use
  /// `driving`: the Directions API has no two-wheeler mode.
  static String travelMode(RoutingProfile profile) => switch (profile) {
    RoutingProfile.foot => 'walking',
    RoutingProfile.bike => 'bicycling',
    RoutingProfile.car => 'driving',
  };

  /// Builds the request URL for one segment. Exposed for tests.
  Uri buildUri(List<GeoPoint> waypoints, RoutingProfile profile) {
    String fmt(GeoPoint p) =>
        '${p.lat.toStringAsFixed(6)},${p.lng.toStringAsFixed(6)}';
    final stops = waypoints.sublist(1, waypoints.length - 1).map(fmt).join('|');
    return Uri.https('maps.googleapis.com', '/maps/api/directions/json', {
      'origin': fmt(waypoints.first),
      'destination': fmt(waypoints.last),
      if (stops.isNotEmpty) 'waypoints': stops,
      'mode': travelMode(profile),
      'key': _apiKey,
    });
  }

  /// Computes the route. See [RoutingEngine.route].
  ///
  /// Failure modes: [RoutingFailureKind.configuration] without an API key or
  /// when Google rejects it; [RoutingFailureKind.noRoute] for
  /// `ZERO_RESULTS` (cycling directions are missing in many countries);
  /// [RoutingFailureKind.rateLimited] for quota errors; transport and server
  /// errors as their own kinds.
  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) async {
    if (_apiKey.isEmpty) {
      throw const RoutingException(
        'Google Directions needs an API key. Add one in Settings.',
        kind: RoutingFailureKind.configuration,
      );
    }
    final segments = <RoutedPath>[];
    var start = 0;
    while (start < waypoints.length - 1) {
      final end = (start + maxPointsPerRequest - 1).clamp(
        0,
        waypoints.length - 1,
      );
      segments.add(
        await _segment(waypoints.sublist(start, end + 1), profile, start),
      );
      start = end;
    }
    return segments.length == 1
        ? segments.single
        : RoutedPath.concatenate(segments, source: id);
  }

  Future<RoutedPath> _segment(
    List<GeoPoint> waypoints,
    RoutingProfile profile,
    int indexOffset,
  ) async {
    final uri = buildUri(waypoints, profile);
    final redacted = uri.replace(
      queryParameters: {...uri.queryParameters, 'key': 'REDACTED'},
    );
    developer.log('GET $redacted', name: 'routing.google');
    final http.Response res;
    try {
      res = await _client.get(uri).timeout(requestTimeout);
    } catch (e) {
      throw transportFailure(_name, e);
    }
    developer.log(
      'HTTP ${res.statusCode}: ${truncateForLog(res.body)}',
      name: 'routing.google',
    );
    final statusFailure = httpStatusFailure(_name, res);
    if (statusFailure != null) throw statusFailure;

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (e) {
      throw RoutingException(
        '$_name returned an invalid response (HTTP ${res.statusCode}).',
        kind: RoutingFailureKind.invalidResponse,
        cause: e,
      );
    }
    final status = body['status'] as String?;
    if (status != 'OK') {
      final detail = body['error_message'] as String? ?? status;
      throw switch (status) {
        'ZERO_RESULTS' => RoutingException(
          '$_name found no route for ${profile.travelModeLabel}. '
                  '${profile == RoutingProfile.bike ? 'Cycling directions are not available in every country.' : ''}'
              .trim(),
          kind: RoutingFailureKind.noRoute,
        ),
        'NOT_FOUND' => const RoutingException(
          '$_name could not place one of the waypoints.',
          kind: RoutingFailureKind.waypointUnreachable,
        ),
        'OVER_QUERY_LIMIT' || 'OVER_DAILY_LIMIT' => const RoutingException(
          '$_name quota exceeded.',
          kind: RoutingFailureKind.rateLimited,
        ),
        'REQUEST_DENIED' => RoutingException(
          'Google rejected the API key: $detail',
          kind: RoutingFailureKind.configuration,
        ),
        'INVALID_REQUEST' || 'MAX_WAYPOINTS_EXCEEDED' => RoutingException(
          '$_name rejected the request: $detail',
          kind: RoutingFailureKind.invalidInput,
        ),
        _ => RoutingException(
          '$_name failed: $detail',
          kind: RoutingFailureKind.serviceUnavailable,
        ),
      };
    }
    try {
      return _parse(body, waypoints, indexOffset);
    } catch (e) {
      throw RoutingException(
        '$_name returned a route that could not be read.',
        kind: RoutingFailureKind.invalidResponse,
        cause: e,
      );
    }
  }

  RoutedPath _parse(
    Map<String, dynamic> body,
    List<GeoPoint> waypoints,
    int indexOffset,
  ) {
    GeoPoint loc(Object? m) => GeoPoint(
      ((m as Map)['lat'] as num).toDouble(),
      (m['lng'] as num).toDouble(),
    );
    WaypointSnap snap(int i, GeoPoint at) => WaypointSnap(
      waypointIndex: indexOffset + i,
      snapped: at,
      distanceM: GeoMath.distanceM(waypoints[i], at),
    );

    // overview_polyline is simplified; concatenating step polylines keeps
    // every bend of the road, which matters for realistic heading changes.
    final route = (body['routes'] as List).first as Map<String, dynamic>;
    final legs = route['legs'] as List;
    final points = <GeoPoint>[];
    final snaps = <WaypointSnap>[];
    var distance = 0.0, duration = 0.0;
    for (var k = 0; k < legs.length; k++) {
      final leg = legs[k] as Map<String, dynamic>;
      distance += ((leg['distance'] as Map)['value'] as num).toDouble();
      duration += ((leg['duration'] as Map)['value'] as num).toDouble();
      if (k < waypoints.length) snaps.add(snap(k, loc(leg['start_location'])));
      if (k == legs.length - 1 && legs.length == waypoints.length - 1) {
        snaps.add(snap(waypoints.length - 1, loc(leg['end_location'])));
      }
      for (final step in leg['steps'] as List) {
        final encoded = ((step as Map)['polyline'] as Map)['points'] as String;
        final decoded = PolylineCodec.decode(encoded);
        // Each step starts where the previous one ended; skip the duplicate.
        points.addAll(points.isEmpty ? decoded : decoded.skip(1));
      }
    }
    return RoutedPath(
      points: points,
      distanceM: distance,
      engineDurationS: duration,
      source: id,
      snaps: snaps,
    );
  }
}
