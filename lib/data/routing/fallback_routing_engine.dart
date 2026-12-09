import 'dart:async';
import 'dart:developer' as developer;
import 'dart:math' as math;

import '../../core/geo/geo_math.dart';
import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/routing/route_validator.dart';
import '../../domain/routing/waypoint_order_optimizer.dart';
import '../../domain/routing/waypoint_preprocessor.dart';
import '../../domain/services/routing_engine.dart';

/// Retry and time limits for [FallbackRoutingEngine].
class RetryPolicy {
  /// Creates a policy.
  const RetryPolicy({
    this.maxRetries = 2,
    this.initialBackoff = const Duration(milliseconds: 500),
    this.maxBackoff = const Duration(seconds: 4),
    this.totalTimeout = const Duration(seconds: 30),
    this.attemptTimeout = const Duration(seconds: 12),
  });

  /// Extra attempts on the same engine after a temporary failure (network,
  /// timeout, rate limit, server error). Other failures move straight to
  /// the next engine.
  final int maxRetries;

  /// Wait before the first retry. Doubles on each further retry.
  final Duration initialBackoff;

  /// Upper bound for one wait, including a server's `Retry-After`.
  final Duration maxBackoff;

  /// Time budget for the whole request across every engine.
  final Duration totalTimeout;

  /// Time limit for one engine attempt, so a hanging engine leaves time for
  /// the next one. Each HTTP request inside an attempt has its own 10 s
  /// limit; an attempt can make more than one (OSRM snap-radius retries).
  final Duration attemptTimeout;

  /// Wait before retry number [retry] (0-based).
  Duration backoff(int retry, {Duration? retryAfter}) {
    final exp = initialBackoff * math.pow(2, retry).toInt();
    final wanted = retryAfter != null && retryAfter > exp ? retryAfter : exp;
    return wanted > maxBackoff ? maxBackoff : wanted;
  }
}

/// Short, user-facing name of an engine id, for messages and the debug view.
String describeEngine(String id) {
  if (id == 'osrm') return 'OSRM public server';
  if (id.startsWith('osrm:')) return 'OSRM at ${id.substring(5)}';
  if (id == 'google') return 'Google Directions';
  if (id == 'straight') return 'Straight lines';
  return id;
}

/// The routing entry point used by the app: validates the waypoints, tries
/// each engine of an ordered chain, and validates every result.
///
/// For each request it:
///
/// 1. Validates coordinates and merges consecutive waypoints closer than
///    5 m (`WaypointPreprocessor`).
/// 2. Optimises the order of intermediate waypoints when
///    [RouteOptions.optimizeOrder] is set (`WaypointOrderOptimizer`), using
///    the first engine's travel-time table, or straight-line distances.
/// 3. Asks each engine in [engines] in turn. Temporary failures (network,
///    timeout, rate limit, 5xx) are retried with exponential backoff; any
///    other failure moves on to the next engine.
/// 4. Rejects results that fail `RouteValidator` and moves on.
/// 5. Maps snapping info and the chosen order back to the caller's
///    waypoint indices.
///
/// When every engine fails, it throws one [RoutingException] whose message
/// names the most useful cause and lists every engine tried.
class FallbackRoutingEngine implements RoutingEngine {
  /// Creates a chain over [engines], tried in order.
  FallbackRoutingEngine({
    required List<RoutingEngine> engines,
    this.policy = const RetryPolicy(),
    Future<void> Function(Duration)? sleep,
  }) : engines = List.unmodifiable(engines),
       _sleep = sleep ?? Future<void>.delayed {
    if (engines.isEmpty) {
      throw ArgumentError.value(engines, 'engines', 'must not be empty');
    }
  }

  /// The engines, in the order they are tried.
  final List<RoutingEngine> engines;

  /// Retry and time limits.
  final RetryPolicy policy;

  final Future<void> Function(Duration) _sleep;

  @override
  String get id => engines.map((e) => e.id).join('>');

  /// Computes the best route through [waypoints] for [profile]. See
  /// [RoutingEngine.route] and the class documentation.
  ///
  /// Failure modes: [RoutingFailureKind.invalidInput] for bad coordinates
  /// (no engine is called); otherwise the most informative failure of all
  /// engines, with every attempt in [RoutingException.attempts].
  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile, {
    RouteOptions options = const RouteOptions(),
  }) async {
    final clock = Stopwatch()..start();
    Duration remaining() => policy.totalTimeout - clock.elapsed;

    final prepared = WaypointPreprocessor.prepare(waypoints);
    final notices = [...prepared.notices];
    var order = List<int>.generate(prepared.points.length, (i) => i);
    if (options.optimizeOrder && prepared.points.length >= 4) {
      final result = await _optimize(prepared.points, profile, remaining);
      order = result.order;
      if (!result.exact) {
        notices.add(
          'With more than ${WaypointOrderOptimizer.exactLimit} stops in '
          'between, the optimised order is approximate.',
        );
      }
    }
    final points = [for (final i in order) prepared.points[i]];

    final attempts = <EngineAttempt>[];
    for (final engine in engines) {
      for (var retry = 0; ; retry++) {
        if (remaining() <= Duration.zero) {
          attempts.add(
            EngineAttempt(
              engineId: engine.id,
              kind: RoutingFailureKind.timeout,
              message: 'Not tried: the time limit was reached.',
            ),
          );
          break;
        }
        try {
          final left = remaining();
          final path = await engine
              .route(points, profile)
              .timeout(
                left < policy.attemptTimeout ? left : policy.attemptTimeout,
              );
          final problem = RouteValidator.check(path, points, profile);
          if (problem != null) {
            throw RoutingException(
              problem,
              kind: RoutingFailureKind.invalidResponse,
            );
          }
          return _finish(path, waypoints, prepared, order, notices);
        } on RoutingException catch (e) {
          final mapped = _mapWaypointIndex(e, prepared, order);
          attempts.add(_attempt(engine, mapped));
          developer.log(
            '${engine.id} failed (${e.kind.name}): ${e.message}',
            name: 'routing',
          );
          if (!e.kind.isTransient || retry >= policy.maxRetries) break;
          final wait = policy.backoff(retry, retryAfter: e.retryAfter);
          if (wait >= remaining()) break;
          await _sleep(wait);
        } on TimeoutException {
          attempts.add(
            EngineAttempt(
              engineId: engine.id,
              kind: RoutingFailureKind.timeout,
              message: 'Did not answer within the time limit.',
            ),
          );
          break;
        } catch (e) {
          attempts.add(
            EngineAttempt(
              engineId: engine.id,
              kind: RoutingFailureKind.invalidResponse,
              message: 'Unexpected error: $e',
            ),
          );
          break;
        }
      }
    }
    throw _summarize(attempts, profile);
  }

  Future<OrderOptimization> _optimize(
    List<GeoPoint> points,
    RoutingProfile profile,
    Duration Function() remaining,
  ) async {
    List<List<double?>>? table;
    // Only the first engine that offers a table is asked; if it fails, the
    // optimiser uses straight-line distances instead.
    final source = engines.whereType<DurationTableSource>().firstOrNull;
    if (source != null) {
      try {
        final limit = remaining() < const Duration(seconds: 10)
            ? remaining()
            : const Duration(seconds: 10);
        final result = await source
            .durationTable(points, profile)
            .timeout(limit);
        if (result.length == points.length) table = result;
      } catch (e) {
        developer.log('Travel-time table failed: $e', name: 'routing');
      }
    }
    table ??= [
      for (final a in points) [for (final b in points) GeoMath.distanceM(a, b)],
    ];
    return WaypointOrderOptimizer.optimize(table);
  }

  EngineAttempt _attempt(RoutingEngine engine, RoutingException e) =>
      EngineAttempt(engineId: engine.id, kind: e.kind, message: e.message);

  /// Rewrites an engine error about routed point `k` so it names the
  /// caller's waypoint number instead.
  RoutingException _mapWaypointIndex(
    RoutingException e,
    PreparedWaypoints prepared,
    List<int> order,
  ) {
    final k = e.waypointIndex;
    if (k == null || k < 0 || k >= order.length) return e;
    final original = prepared.keptIndex[order[k]];
    return RoutingException(
      e.kind == RoutingFailureKind.waypointUnreachable
          ? e.message.replaceFirst(
              RegExp(r'^Waypoint \d+'),
              'Waypoint ${original + 1}',
            )
          : e.message,
      kind: e.kind,
      waypointIndex: original,
      cause: e.cause,
    );
  }

  RoutedPath _finish(
    RoutedPath path,
    List<GeoPoint> original,
    PreparedWaypoints prepared,
    List<int> order,
    List<String> notices,
  ) {
    // Position in the routed list for each merged point.
    final positionOf = <int, int>{
      for (var k = 0; k < order.length; k++) order[k]: k,
    };
    final snaps = <WaypointSnap>[];
    for (var i = 0; i < original.length; i++) {
      final k = positionOf[prepared.mergedInto[i]]!;
      final s = path.snapFor(k);
      if (s == null) continue;
      snaps.add(
        WaypointSnap(
          waypointIndex: i,
          snapped: s.snapped,
          distanceM: GeoMath.distanceM(original[i], s.snapped),
        ),
      );
    }
    final reordered = order.indexed.any((e) => e.$1 != e.$2);
    final waypointOrder = reordered
        ? [
            for (final m in order)
              for (var i = 0; i < original.length; i++)
                if (prepared.mergedInto[i] == m) i,
          ]
        : null;
    if (reordered) {
      notices.add('Stops were reordered to shorten the travel time.');
    }
    return RoutedPath(
      points: path.points,
      distanceM: path.distanceM,
      engineDurationS: path.engineDurationS,
      source: path.source,
      snaps: snaps,
      waypointOrder: waypointOrder,
      notices: notices,
    );
  }

  static const _precedence = [
    RoutingFailureKind.invalidInput,
    RoutingFailureKind.waypointUnreachable,
    RoutingFailureKind.noRoute,
    RoutingFailureKind.rateLimited,
    RoutingFailureKind.serviceUnavailable,
    RoutingFailureKind.timeout,
    RoutingFailureKind.invalidResponse,
    RoutingFailureKind.network,
    RoutingFailureKind.configuration,
  ];

  RoutingException _summarize(
    List<EngineAttempt> attempts,
    RoutingProfile profile,
  ) {
    // Keep the last attempt per engine for the summary line.
    final lastByEngine = <String, EngineAttempt>{};
    for (final a in attempts) {
      lastByEngine[a.engineId] = a;
    }
    final kinds = lastByEngine.values.map((a) => a.kind).toSet();
    final kind = _precedence.firstWhere(
      kinds.contains,
      orElse: () => RoutingFailureKind.invalidResponse,
    );
    final primary = lastByEngine.values.firstWhere((a) => a.kind == kind);
    final mode = profile.travelModeLabel;
    final headline = switch (kind) {
      RoutingFailureKind.network =>
        'No network connection. Check your internet connection and retry.',
      RoutingFailureKind.timeout =>
        'The routing service took too long to answer. Retry in a moment.',
      RoutingFailureKind.rateLimited =>
        'The routing service is busy (rate limited). Wait a minute and retry.',
      RoutingFailureKind.serviceUnavailable ||
      RoutingFailureKind.invalidResponse =>
        'The routing service is unavailable right now. Retry in a moment.',
      RoutingFailureKind.noRoute =>
        'No route found for $mode between these waypoints. Try another '
            'vehicle or move the waypoints.',
      RoutingFailureKind.waypointUnreachable =>
        '${primary.message} Move it closer to a road or path.',
      RoutingFailureKind.invalidInput => primary.message,
      RoutingFailureKind.configuration => primary.message,
    };
    final tried = lastByEngine.values
        .map((a) => '${describeEngine(a.engineId)}: ${a.message}')
        .join('; ');
    final waypointIndex = kind == RoutingFailureKind.waypointUnreachable
        ? _waypointIndexFor(attempts, kind)
        : null;
    return RoutingException(
      engines.length == 1 && kind == RoutingFailureKind.invalidInput
          ? headline
          : '$headline\nTried: $tried',
      kind: kind,
      waypointIndex: waypointIndex,
      attempts: List.unmodifiable(attempts),
    );
  }

  int? _waypointIndexFor(List<EngineAttempt> attempts, RoutingFailureKind k) {
    for (final a in attempts.reversed) {
      if (a.kind != k) continue;
      final m = RegExp(r'^Waypoint (\d+)').firstMatch(a.message);
      if (m != null) return int.parse(m.group(1)!) - 1;
    }
    return null;
  }
}
