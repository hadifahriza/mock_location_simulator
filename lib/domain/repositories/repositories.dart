import '../entities/app_settings.dart';
import '../entities/sim_route.dart';

/// Persists saved routes.
abstract interface class RouteRepository {
  /// All saved routes, newest first.
  List<SimRoute> getAll();

  /// Inserts or replaces [route] by id.
  Future<void> save(SimRoute route);

  /// Deletes the route with [id]. No-op if it does not exist.
  Future<void> delete(String id);
}

/// Persists [AppSettings].
abstract interface class SettingsRepository {
  /// Current settings, or defaults when nothing was saved.
  AppSettings load();

  /// Saves [settings].
  Future<void> save(AppSettings settings);
}

/// Persists the running simulation so it can be restored after the OS kills
/// the process.
abstract interface class SimulationSnapshotStore {
  /// The last saved snapshot, or `null`.
  Map<String, dynamic>? load();

  /// Saves [snapshot], replacing the previous one.
  Future<void> save(Map<String, dynamic> snapshot);

  /// Removes the snapshot.
  Future<void> clear();
}
