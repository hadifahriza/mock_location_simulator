import '../entities/geo_point.dart';
import '../entities/routed_path.dart';
import '../entities/vehicle.dart';

/// Options that change how a route is computed.
class RouteOptions {
  /// Creates options. The defaults keep the user's waypoint order.
  const RouteOptions({this.optimizeOrder = false});

  /// Reorders the intermediate waypoints to minimise total travel time. The
  /// first and last waypoints never move. The chosen order is reported in
  /// [RoutedPath.waypointOrder].
  final bool optimizeOrder;

  /// Stable string form, used in cache keys.
  String get cacheKey => 'opt=${optimizeOrder ? 1 : 0}';

  @override
  bool operator ==(Object other) =>
      other is RouteOptions && other.optimizeOrder == optimizeOrder;

  @override
  int get hashCode => optimizeOrder.hashCode;
}

/// Computes a road-following path through a list of waypoints.
///
/// Leaf implementations (OSRM, Google, straight line) live in
/// `lib/data/routing/`. The app talks to one composed engine: a
/// `CachingRoutingEngine` around a `FallbackRoutingEngine`, which validates
/// the input, tries each leaf engine in order with retries, and validates the
/// result. See `docs/ARCHITECTURE.md`.
abstract interface class RoutingEngine {
  /// Short identifier used in cache keys, logs and the debug view, for
  /// example `osrm` or `google`.
  String get id;

  /// Returns a path that visits [waypoints] using [profile].
  ///
  /// Inputs: [waypoints] has at least two entries, in visiting order, as
  /// WGS84 latitude/longitude. [options] can ask for an optimised order;
  /// leaf engines ignore it and always keep the given order.
  ///
  /// Output: a [RoutedPath] whose polyline starts near the first waypoint
  /// and ends near the last one, with per-waypoint snapping in
  /// [RoutedPath.snaps] when the engine reports it.
  ///
  /// Failure modes: throws [RoutingException]. Its [RoutingException.kind]
  /// says why (no network, timeout, rate limit, service error, no route for
  /// this profile, waypoint unreachable, invalid input or configuration).
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  });
}

/// An engine that can return a travel-time matrix, used to optimise the
/// waypoint order. OSRM implements it with its `table` service.
abstract interface class DurationTableSource {
  /// Returns `table[i][j]`, the travel time in seconds from `points[i]` to
  /// `points[j]` for [profile]. An entry is `null` when no route exists.
  ///
  /// Throws [RoutingException] on failure. Callers treat a failure as
  /// "no table" and fall back to straight-line distances.
  Future<List<List<double?>>> durationTable(
    List<GeoPoint> points,
    RoutingProfile profile,
  );
}

/// Why a routing request failed.
enum RoutingFailureKind {
  /// The device could not reach the server.
  network,

  /// The server did not answer in time.
  timeout,

  /// The server refused the request because of its rate limit (HTTP 429 or
  /// a quota error).
  rateLimited,

  /// The server answered with an error page or a temporary error (HTTP 5xx).
  serviceUnavailable,

  /// The server answered, but its response was malformed or failed
  /// validation (for example, a walking route at car speed).
  invalidResponse,

  /// No road usable by the selected vehicle connects the waypoints.
  noRoute,

  /// A waypoint is too far from any road usable by the selected vehicle.
  waypointUnreachable,

  /// The waypoints themselves are invalid (out of range, all identical).
  invalidInput,

  /// The engine is not set up (for example, a missing API key).
  configuration;

  /// Whether trying the same engine again may succeed.
  bool get isTransient => switch (this) {
    network || timeout || rateLimited || serviceUnavailable => true,
    _ => false,
  };
}

/// One engine's attempt within a fallback chain, for error messages and the
/// debug view.
class EngineAttempt {
  /// Records that [engineId] failed with [kind] and [message].
  const EngineAttempt({
    required this.engineId,
    required this.kind,
    required this.message,
  });

  /// The engine's [RoutingEngine.id].
  final String engineId;

  /// Why it failed.
  final RoutingFailureKind kind;

  /// The engine's own error message.
  final String message;

  @override
  String toString() => '$engineId: $message';
}

/// Thrown when routing fails. [message] is safe to show to users.
class RoutingException implements Exception {
  /// Creates an exception with a user-facing [message].
  const RoutingException(
    this.message, {
    this.kind = RoutingFailureKind.invalidResponse,
    this.cause,
    this.waypointIndex,
    this.retryAfter,
    this.attempts = const [],
  });

  /// User-facing description of the failure.
  final String message;

  /// Why the request failed.
  final RoutingFailureKind kind;

  /// Underlying error, for logs.
  final Object? cause;

  /// Zero-based index of the waypoint that caused the failure, when known.
  final int? waypointIndex;

  /// How long the server asked the client to wait, for [RoutingFailureKind.rateLimited].
  final Duration? retryAfter;

  /// Every engine that was tried and why it failed. Empty for a single
  /// engine's own error.
  final List<EngineAttempt> attempts;

  @override
  String toString() => 'RoutingException(${kind.name}): $message';
}

/// Human-readable names for routing profiles, used in messages.
extension RoutingProfileText on RoutingProfile {
  /// For example "walking" or "motor vehicles".
  String get travelModeLabel => switch (this) {
    RoutingProfile.foot => 'walking',
    RoutingProfile.bike => 'cycling',
    RoutingProfile.car => 'motor vehicles',
  };
}
