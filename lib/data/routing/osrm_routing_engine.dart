import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';
import 'polyline_codec.dart';

/// Routing through an OSRM server (Open Source Routing Machine).
///
/// By default it uses the free FOSSGIS instances at routing.openstreetmap.de,
/// which run one server per profile (`routed-car`, `routed-bike`,
/// `routed-foot`). The well-known router.project-osrm.org demo only has a car
/// profile, so it is not the default. Pass [baseUrl] to use a self-hosted
/// server instead; the profile is then sent in the URL path.
///
/// Public servers are rate limited and meant for light use. Responses are
/// cached by `CachingRoutingEngine` to keep the request count low.
class OsrmRoutingEngine implements RoutingEngine {
  /// Creates an engine. An empty [baseUrl] selects the public servers.
  OsrmRoutingEngine({required this._client, String baseUrl = ''})
    : _baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  final http.Client _client;
  final String _baseUrl;

  @override
  String get id => _baseUrl.isEmpty ? 'osrm' : 'osrm:$_baseUrl';

  /// Builds the request URL. Exposed for tests.
  Uri buildUri(List<GeoPoint> waypoints, RoutingProfile profile) {
    // OSRM expects lng,lat order.
    final coords = waypoints
        .map((p) => '${p.lng.toStringAsFixed(6)},${p.lat.toStringAsFixed(6)}')
        .join(';');
    final String prefix;
    if (_baseUrl.isEmpty) {
      final server = switch (profile) {
        RoutingProfile.foot => 'routed-foot',
        RoutingProfile.bike => 'routed-bike',
        RoutingProfile.car => 'routed-car',
      };
      // The FOSSGIS servers ignore the profile segment; "driving" is the
      // conventional placeholder.
      prefix = 'https://routing.openstreetmap.de/$server/route/v1/driving';
    } else {
      final osrmProfile = switch (profile) {
        RoutingProfile.foot => 'foot',
        RoutingProfile.bike => 'bike',
        RoutingProfile.car => 'driving',
      };
      prefix = '$_baseUrl/route/v1/$osrmProfile';
    }
    return Uri.parse(
      '$prefix/$coords?overview=full&geometries=polyline6&steps=false',
    );
  }

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile,
  ) async {
    final uri = buildUri(waypoints, profile);
    final http.Response res;
    try {
      res = await _client
          .get(uri, headers: {'User-Agent': 'MockLocationSimulator/0.1'})
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      throw RoutingException(
        'Could not reach the routing server. Check your connection.',
        cause: e,
      );
    }
    if (res.statusCode == 429) {
      throw const RoutingException(
        'The routing server is busy (rate limited). Try again in a minute.',
      );
    }
    final Map<String, dynamic> body;
    try {
      body = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (e) {
      throw RoutingException(
        'Routing server returned an invalid response (HTTP ${res.statusCode}).',
        cause: e,
      );
    }
    if (body['code'] != 'Ok') {
      final msg = body['message'] as String? ?? body['code']?.toString();
      throw RoutingException(
        body['code'] == 'NoRoute'
            ? 'No route found between these waypoints for this vehicle.'
            : 'Routing failed: $msg',
      );
    }
    final route = (body['routes'] as List).first as Map<String, dynamic>;
    final points = PolylineCodec.decode(
      route['geometry'] as String,
      precision: 6,
    );
    return RoutedPath(
      points: points,
      distanceM: (route['distance'] as num).toDouble(),
      engineDurationS: (route['duration'] as num?)?.toDouble(),
      source: 'osrm',
    );
  }
}
