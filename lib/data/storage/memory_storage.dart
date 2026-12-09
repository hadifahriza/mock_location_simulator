import '../../domain/entities/app_settings.dart';
import '../../domain/entities/sim_route.dart';
import '../../domain/repositories/repositories.dart';

/// In-memory [RouteRepository] for tests and previews.
class MemoryRouteRepository implements RouteRepository {
  /// Creates a repository seeded with [initial] routes.
  MemoryRouteRepository([List<SimRoute> initial = const []]) {
    for (final r in initial) {
      _routes[r.id] = r;
    }
  }

  final _routes = <String, SimRoute>{};

  @override
  List<SimRoute> getAll() =>
      _routes.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  @override
  Future<void> save(SimRoute route) async => _routes[route.id] = route;

  @override
  Future<void> delete(String id) async => _routes.remove(id);
}

/// In-memory [SettingsRepository] for tests and previews.
class MemorySettingsRepository implements SettingsRepository {
  /// Creates a repository holding [settings].
  MemorySettingsRepository([this.settings = const AppSettings()]);

  /// Current value.
  AppSettings settings;

  @override
  AppSettings load() => settings;

  @override
  Future<void> save(AppSettings settings) async => this.settings = settings;
}

/// In-memory [SimulationSnapshotStore] for tests and previews.
class MemorySnapshotStore implements SimulationSnapshotStore {
  Map<String, dynamic>? _value;

  @override
  Map<String, dynamic>? load() => _value;

  @override
  Future<void> save(Map<String, dynamic> snapshot) async => _value = snapshot;

  @override
  Future<void> clear() async => _value = null;
}
