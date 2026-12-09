import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../data/geocoding/nominatim_place_search.dart';
import '../data/platform/android_background_runner.dart';
import '../data/platform/android_mock_location_provider.dart';
import '../data/platform/device_location_service.dart';
import '../data/routing/caching_routing_engine.dart';
import '../data/routing/fallback_routing_engine.dart';
import '../data/routing/routing_engine_chain.dart';
import '../data/storage/hive_storage.dart';
import '../domain/entities/app_settings.dart';
import '../domain/entities/routed_path.dart';
import '../domain/entities/sim_route.dart';
import '../domain/repositories/repositories.dart';
import '../domain/services/background_runner.dart';
import '../domain/services/mock_location_provider.dart';
import '../domain/services/place_search_service.dart';
import '../domain/services/routing_engine.dart';

// ---------------------------------------------------------------------------
// Infrastructure. Every provider here is an interface, so tests replace them
// with in-memory fakes via ProviderScope overrides.
// ---------------------------------------------------------------------------

/// Opened Hive boxes. Overridden in `main()` after `HiveStorage.open()`.
final hiveStorageProvider = Provider<HiveStorage>(
  (ref) => throw UnimplementedError('hiveStorageProvider must be overridden'),
);

/// Saved route persistence.
final routeRepositoryProvider = Provider<RouteRepository>(
  (ref) => HiveRouteRepository(ref.watch(hiveStorageProvider).routes),
);

/// Settings persistence.
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => HiveSettingsRepository(ref.watch(hiveStorageProvider).settings),
);

/// Persistence of the running simulation, for restore after a process kill.
final snapshotStoreProvider = Provider<SimulationSnapshotStore>(
  (ref) => HiveSimulationSnapshotStore(ref.watch(hiveStorageProvider).snapshot),
);

/// Storage for cached routing responses.
final routingCacheStoreProvider = Provider<RoutingCacheStore>(
  (ref) => HiveRoutingCacheStore(ref.watch(hiveStorageProvider).routingCache),
);

/// Shared HTTP client, closed when the scope is disposed.
final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// Whether this platform can deliver system-wide mock locations.
final isAndroidProvider = Provider<bool>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
);

/// Delivers fixes to the OS (Android) or does nothing (other platforms).
final mockLocationProvider = Provider<MockLocationProvider>(
  (ref) => ref.watch(isAndroidProvider)
      ? AndroidMockLocationProvider()
      : const UnsupportedMockLocationProvider(),
);

/// Foreground service controller (Android) or no-op.
final backgroundRunnerProvider = Provider<BackgroundRunner>(
  (ref) => ref.watch(isAndroidProvider)
      ? AndroidBackgroundRunner()
      : const NoopBackgroundRunner(),
);

/// Reads the device's real (or currently simulated) position.
final deviceLocationProvider = Provider<DeviceLocationService>(
  (ref) => const GeolocatorLocationService(),
);

/// Place search used by the map search bar.
final placeSearchProvider = Provider<PlaceSearchService>(
  (ref) => NominatimPlaceSearch(client: ref.watch(httpClientProvider)),
);

/// Delay between the last route edit and the routing request, so dragging
/// or rapid taps cause one request instead of many. Tests set it to zero.
final routingDebounceProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 500),
);

// ---------------------------------------------------------------------------
// Settings and routing.
// ---------------------------------------------------------------------------

/// Current [AppSettings]; changes are persisted immediately.
final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

/// Holds and persists [AppSettings].
class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.read(settingsRepositoryProvider).load();

  /// Applies [update] to the current settings and saves the result.
  ///
  /// Changing a routing setting (engine, OSRM URL, Google key) clears the
  /// routing cache, so no route computed under the old settings is reused.
  Future<void> update(AppSettings Function(AppSettings) update) async {
    final before = state;
    state = update(state);
    await ref.read(settingsRepositoryProvider).save(state);
    if (before.routingEngine != state.routingEngine ||
        before.osrmBaseUrl != state.osrmBaseUrl ||
        before.googleApiKey != state.googleApiKey) {
      await ref.read(routingCacheStoreProvider).clear();
    }
  }
}

/// The app's routing entry point: a [CachingRoutingEngine] around a
/// [FallbackRoutingEngine] over the chain from [buildRoutingChain].
///
/// The UI only sees the [RoutingEngine] interface; which engine produced a
/// route is in [RoutedPath.source], shown in the route builder's debug
/// section. Only watches the routing-related fields, so toggling jitter does
/// not rebuild the engine and re-route the draft.
final routingEngineProvider = Provider<RoutingEngine>((ref) {
  final (type, osrmUrl, googleKey) = ref.watch(
    settingsProvider.select(
      (s) => (s.routingEngine, s.osrmBaseUrl, s.googleApiKey),
    ),
  );
  final chain = buildRoutingChain(
    AppSettings(
      routingEngine: type,
      osrmBaseUrl: osrmUrl,
      googleApiKey: googleKey,
    ),
    ref.watch(httpClientProvider),
  );
  final engine = FallbackRoutingEngine(engines: chain);
  // Straight lines are computed locally: nothing to cache.
  if (type == RoutingEngineType.straightLine) return engine;
  return CachingRoutingEngine(
    inner: engine,
    store: ref.watch(routingCacheStoreProvider),
  );
});

// ---------------------------------------------------------------------------
// Saved routes.
// ---------------------------------------------------------------------------

/// Saved routes, newest first.
final savedRoutesProvider =
    NotifierProvider<SavedRoutesNotifier, List<SimRoute>>(
      SavedRoutesNotifier.new,
    );

/// Lists, saves and deletes routes through [RouteRepository].
class SavedRoutesNotifier extends Notifier<List<SimRoute>> {
  @override
  List<SimRoute> build() => ref.read(routeRepositoryProvider).getAll();

  /// Inserts or replaces [route].
  Future<void> save(SimRoute route) async {
    final repo = ref.read(routeRepositoryProvider);
    await repo.save(route);
    state = repo.getAll();
  }

  /// Deletes the route with [id].
  Future<void> delete(String id) async {
    final repo = ref.read(routeRepositoryProvider);
    await repo.delete(id);
    state = repo.getAll();
  }
}
