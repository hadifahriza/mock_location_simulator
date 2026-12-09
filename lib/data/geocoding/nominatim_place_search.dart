import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/entities/geo_point.dart';
import '../../domain/services/place_search_service.dart';

/// Place search using OpenStreetMap Nominatim.
///
/// Nominatim's usage policy allows at most one request per second and
/// requires an identifying User-Agent, and forbids client-side autocomplete
/// on every keystroke. The search field therefore debounces input, and this
/// class additionally enforces a one-second gap between requests.
class NominatimPlaceSearch implements PlaceSearchService {
  /// Creates a search client.
  NominatimPlaceSearch({required this._client});

  final http.Client _client;
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Future<List<PlaceSuggestion>> search(String query, {GeoPoint? near}) async {
    final q = query.trim();
    if (q.length < 3) return const [];

    final wait =
        const Duration(seconds: 1) - DateTime.now().difference(_lastRequest);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    _lastRequest = DateTime.now();

    final params = {
      'q': q,
      'format': 'jsonv2',
      'limit': '6',
      'addressdetails': '0',
      if (near != null) ...{
        // Prefer (not restrict to) results within roughly 50 km.
        'viewbox':
            '${near.lng - 0.5},${near.lat + 0.5},'
            '${near.lng + 0.5},${near.lat - 0.5}',
      },
    };
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', params);
    final res = await _client
        .get(
          uri,
          headers: {
            'User-Agent': 'MockLocationSimulator/0.1 (Flutter developer tool)',
            'Accept-Language': 'en',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return const [];

    final list = jsonDecode(res.body) as List<dynamic>;
    return list.map((e) {
      final m = e as Map<String, dynamic>;
      final display = m['display_name'] as String? ?? '';
      final name = (m['name'] as String?)?.isNotEmpty == true
          ? m['name'] as String
          : display.split(',').first;
      return PlaceSuggestion(
        name: name,
        description: display,
        point: GeoPoint(
          double.parse(m['lat'] as String),
          double.parse(m['lon'] as String),
        ),
      );
    }).toList();
  }
}
