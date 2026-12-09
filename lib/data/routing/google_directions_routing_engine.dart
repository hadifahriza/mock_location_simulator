import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';
import 'polyline_codec.dart';

/// Routing through the Google Directions API.
///
/// Requires an API key with the Directions API enabled and billing set up.
/// The key is sent only to maps.googleapis.com and stored only on the device.
class GoogleDirectionsRoutingEngine implements RoutingEngine {
  /// Creates an engine that authenticates with [apiKey].
  GoogleDirectionsRoutingEngine({required this._client, required String apiKey})
    : _apiKey = apiKey.trim();

  final http.Client _client;
  final String _apiKey;

  /// Google allows up to 25 intermediate waypoints per request.
  static const maxIntermediateWaypoints = 25;

  @override
  String get id => 'google';

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile,
  ) async {
    if (_apiKey.isEmpty) {
      throw const RoutingException(
        'Google Directions needs an API key. Add one in Settings or switch to OSRM.',
      );
    }
    if (waypoints.length - 2 > maxIntermediateWaypoints) {
      throw const RoutingException(
        'Google Directions supports at most 27 waypoints per route.',
      );
    }
    String fmt(GeoPoint p) =>
        '${p.lat.toStringAsFixed(6)},${p.lng.toStringAsFixed(6)}';
    final mode = switch (profile) {
      RoutingProfile.foot => 'walking',
      RoutingProfile.bike => 'bicycling',
      RoutingProfile.car => 'driving',
    };
    final via = waypoints
        .sublist(1, waypoints.length - 1)
        .map((p) => 'via:${fmt(p)}')
        .join('|');
    final uri = Uri.https('maps.googleapis.com', '/maps/api/directions/json', {
      'origin': fmt(waypoints.first),
      'destination': fmt(waypoints.last),
      if (via.isNotEmpty) 'waypoints': via,
      'mode': mode,
      'key': _apiKey,
    });

    final http.Response res;
    try {
      res = await _client.get(uri).timeout(const Duration(seconds: 20));
    } catch (e) {
      throw RoutingException(
        'Could not reach Google Directions. Check your connection.',
        cause: e,
      );
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final status = body['status'] as String?;
    if (status != 'OK') {
      final detail = body['error_message'] as String? ?? status;
      throw RoutingException(switch (status) {
        'ZERO_RESULTS' => 'No route found between these waypoints.',
        'REQUEST_DENIED' => 'Google rejected the API key: $detail',
        'OVER_QUERY_LIMIT' => 'Google Directions quota exceeded.',
        _ => 'Google Directions failed: $detail',
      });
    }

    // overview_polyline is simplified; concatenating step polylines keeps
    // every bend of the road, which matters for realistic heading changes.
    final route = (body['routes'] as List).first as Map<String, dynamic>;
    final points = <GeoPoint>[];
    var distance = 0.0, duration = 0.0;
    for (final leg in route['legs'] as List) {
      final legMap = leg as Map<String, dynamic>;
      distance += ((legMap['distance'] as Map)['value'] as num).toDouble();
      duration += ((legMap['duration'] as Map)['value'] as num).toDouble();
      for (final step in legMap['steps'] as List) {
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
      source: 'google',
    );
  }
}
