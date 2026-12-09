import 'dart:convert';

import 'package:hive_ce/hive_ce.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/app_settings.dart';
import '../../domain/entities/sim_route.dart';
import '../../domain/repositories/repositories.dart';
import '../routing/caching_routing_engine.dart';

/// Opens every Hive box the app uses.
///
/// Hive (the maintained `hive_ce` fork) was chosen because it is pure Dart,
/// fast, and needs no native setup. Values are stored as JSON strings rather
/// than with generated type adapters: the data is small, it keeps the build
/// free of code generation, and the stored format matches the JSON export.
class HiveStorage {
  HiveStorage._(this.routes, this.settings, this.snapshot, this.routingCache);

  /// Saved routes, keyed by route id.
  final Box<String> routes;

  /// App settings under a single key.
  final Box<String> settings;

  /// The active simulation snapshot under a single key.
  final Box<String> snapshot;

  /// Cached routing responses, keyed by request hash.
  final Box<String> routingCache;

  /// Initializes Hive in the app support directory and opens all boxes.
  ///
  /// Uses plain `hive_ce` rather than `hive_ce_flutter`: the latter builds a
  /// native zlib helper with the host C compiler, which only adds setup
  /// requirements for a few lines of path handling.
  static Future<HiveStorage> open() async {
    final dir = await getApplicationSupportDirectory();
    Hive.init('${dir.path}/hive');
    return HiveStorage._(
      await Hive.openBox<String>('routes'),
      await Hive.openBox<String>('settings'),
      await Hive.openBox<String>('simulation_snapshot'),
      await Hive.openBox<String>('routing_cache'),
    );
  }
}

/// [RouteRepository] backed by a Hive box.
class HiveRouteRepository implements RouteRepository {
  /// Creates a repository over [box].
  HiveRouteRepository(this._box);

  final Box<String> _box;

  @override
  List<SimRoute> getAll() {
    final list = <SimRoute>[];
    for (final raw in _box.values) {
      try {
        list.add(SimRoute.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {
        // Skip a corrupt entry rather than losing every saved route.
      }
    }
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  Future<void> save(SimRoute route) =>
      _box.put(route.id, jsonEncode(route.toJson()));

  @override
  Future<void> delete(String id) => _box.delete(id);
}

/// [SettingsRepository] backed by a Hive box.
class HiveSettingsRepository implements SettingsRepository {
  /// Creates a repository over [box].
  HiveSettingsRepository(this._box);

  final Box<String> _box;
  static const _key = 'app_settings';

  @override
  AppSettings load() {
    final raw = _box.get(_key);
    if (raw == null) return const AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const AppSettings();
    }
  }

  @override
  Future<void> save(AppSettings settings) =>
      _box.put(_key, jsonEncode(settings.toJson()));
}

/// [SimulationSnapshotStore] backed by a Hive box.
class HiveSimulationSnapshotStore implements SimulationSnapshotStore {
  /// Creates a store over [box].
  HiveSimulationSnapshotStore(this._box);

  final Box<String> _box;
  static const _key = 'active';

  @override
  Map<String, dynamic>? load() {
    final raw = _box.get(_key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(Map<String, dynamic> snapshot) =>
      _box.put(_key, jsonEncode(snapshot));

  @override
  Future<void> clear() => _box.delete(_key);
}

/// [RoutingCacheStore] backed by a Hive box.
class HiveRoutingCacheStore implements RoutingCacheStore {
  /// Creates a store over [box].
  HiveRoutingCacheStore(this._box);

  final Box<String> _box;

  @override
  String? read(String key) => _box.get(key);

  @override
  Future<void> write(String key, String value) => _box.put(key, value);

  @override
  Future<void> clear() => _box.clear();
}
