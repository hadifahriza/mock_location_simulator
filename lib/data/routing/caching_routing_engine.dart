import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/routing_engine.dart';

/// Key-value storage used by [CachingRoutingEngine].
abstract interface class RoutingCacheStore {
  /// Returns the stored JSON for [key], or `null`.
  String? read(String key);

  /// Stores [value] under [key].
  Future<void> write(String key, String value);

  /// Removes every entry.
  Future<void> clear();
}

/// In-memory [RoutingCacheStore], used in tests.
class MemoryRoutingCacheStore implements RoutingCacheStore {
  final _map = <String, String>{};

  @override
  String? read(String key) => _map[key];

  @override
  Future<void> write(String key, String value) async => _map[key] = value;

  @override
  Future<void> clear() async => _map.clear();
}

/// Decorator that caches another engine's responses to save API quota.
///
/// Routes are keyed by engine id, profile and waypoints rounded to 5 decimal
/// places (about 1 m), so tiny coordinate differences still hit the cache.
class CachingRoutingEngine implements RoutingEngine {
  /// Wraps the `inner` engine, storing results in `store` for [ttl].
  CachingRoutingEngine({
    required this._inner,
    required this._store,
    this.ttl = const Duration(days: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final RoutingEngine _inner;
  final RoutingCacheStore _store;
  final DateTime Function() _clock;

  /// How long a cached route stays valid. Roads rarely change, but a TTL
  /// keeps the cache from growing forever with stale entries.
  final Duration ttl;

  @override
  String get id => _inner.id;

  /// Cache key for a request. Exposed for tests.
  String keyFor(List<GeoPoint> waypoints, RoutingProfile profile) {
    final raw = [
      _inner.id,
      profile.name,
      ...waypoints.map(
        (p) => '${p.lat.toStringAsFixed(5)},${p.lng.toStringAsFixed(5)}',
      ),
    ].join('|');
    return sha1.convert(utf8.encode(raw)).toString();
  }

  @override
  Future<RoutedPath> route(
    List<GeoPoint> waypoints,
    RoutingProfile profile,
  ) async {
    final key = keyFor(waypoints, profile);
    final hit = _store.read(key);
    if (hit != null) {
      try {
        final json = jsonDecode(hit) as Map<String, dynamic>;
        final savedAt = DateTime.parse(json['savedAt'] as String);
        if (_clock().difference(savedAt) < ttl) {
          final path = RoutedPath.fromJson(
            Map<String, dynamic>.from(json['path'] as Map),
          );
          return path.withSource('cache:${path.source}');
        }
      } catch (_) {
        // Corrupt or old-format entry: fall through and refetch.
      }
    }
    final path = await _inner.route(waypoints, profile);
    await _store.write(
      key,
      jsonEncode({
        'savedAt': _clock().toUtc().toIso8601String(),
        'path': path.toJson(),
      }),
    );
    return path;
  }
}
