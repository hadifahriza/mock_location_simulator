import 'package:http/http.dart' as http;

import '../../domain/entities/app_settings.dart';
import '../../domain/services/routing_engine.dart';
import 'google_directions_routing_engine.dart';
import 'osrm_routing_engine.dart';
import 'straight_line_routing_engine.dart';

/// Builds the ordered list of engines that `FallbackRoutingEngine` tries.
///
/// The engine selected in Settings goes first. The others follow as
/// fallbacks, and only when they can work:
///
/// - OSRM selected: the custom OSRM server (if a URL is set), the public
///   OSRM servers, then Google Directions (if an API key is set).
/// - Google selected: Google Directions, the custom OSRM server (if set),
///   then the public OSRM servers.
/// - Straight lines selected: straight lines only. The chain never falls
///   back to straight lines on its own, because they ignore roads.
///
/// API keys and URLs come from [settings]; nothing is hard-coded.
List<RoutingEngine> buildRoutingChain(
  AppSettings settings,
  http.Client client,
) {
  final customUrl = settings.osrmBaseUrl.trim();
  final googleKey = settings.googleApiKey.trim();
  final custom = customUrl.isEmpty
      ? null
      : OsrmRoutingEngine(client: client, baseUrl: customUrl);
  final public = OsrmRoutingEngine(client: client);
  final google = GoogleDirectionsRoutingEngine(
    client: client,
    apiKey: googleKey,
  );
  return switch (settings.routingEngine) {
    RoutingEngineType.straightLine => const [StraightLineRoutingEngine()],
    RoutingEngineType.osrm => [
      ?custom,
      public,
      if (googleKey.isNotEmpty) google,
    ],
    // Google stays first even without a key, so the error explains why it
    // was skipped.
    RoutingEngineType.google => [google, ?custom, public],
  };
}
