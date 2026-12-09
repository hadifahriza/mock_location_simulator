import 'dart:async';

import 'package:flutter_riverpod/misc.dart';
import 'package:mock_location_simulator/data/routing/caching_routing_engine.dart';
import 'package:mock_location_simulator/data/routing/straight_line_routing_engine.dart';
import 'package:mock_location_simulator/data/storage/memory_storage.dart';
import 'package:mock_location_simulator/domain/services/background_runner.dart';
import 'package:mock_location_simulator/domain/services/mock_location_provider.dart';
import 'package:mock_location_simulator/domain/services/routing_engine.dart';
import 'package:mock_location_simulator/presentation/providers.dart';

/// Records calls instead of talking to Android.
class FakeMockLocationProvider implements MockLocationProvider {
  FakeMockLocationProvider({this.ready = true, this.failStart = false});

  final bool ready;
  final bool failStart;
  bool started = false;
  int stopCalls = 0;
  final pushed = <MockFix>[];

  @override
  Future<MockLocationReadiness> checkReadiness() async => MockLocationReadiness(
    supported: true,
    developerOptionsEnabled: ready,
    selectedAsMockApp: ready,
  );

  @override
  Future<void> start() async {
    if (failStart) {
      throw const MockLocationException(
        MockLocationErrorCode.notMockApp,
        'not the mock app',
      );
    }
    started = true;
  }

  @override
  Future<void> push(MockFix fix) async => pushed.add(fix);

  @override
  Future<void> stop() async {
    stopCalls++;
    started = false;
  }

  @override
  Future<void> openDeveloperSettings() async {}
}

/// Records service calls and lets tests emit notification actions.
class FakeBackgroundRunner implements BackgroundRunner {
  bool running = false;
  final controller = StreamController<BackgroundAction>.broadcast();

  @override
  Stream<BackgroundAction> get actions => controller.stream;

  @override
  Future<void> start({required String title, required String text}) async =>
      running = true;

  @override
  Future<void> update({
    required String title,
    required String text,
    required bool paused,
  }) async {}

  @override
  Future<void> stop() async => running = false;
}

/// Overrides that replace every platform and storage dependency.
List<Override> testOverrides({
  MemoryRouteRepository? routes,
  MemorySnapshotStore? snapshots,
  FakeMockLocationProvider? mock,
  FakeBackgroundRunner? background,
  RoutingEngine? routingEngine,
}) => [
  routeRepositoryProvider.overrideWithValue(routes ?? MemoryRouteRepository()),
  settingsRepositoryProvider.overrideWithValue(MemorySettingsRepository()),
  snapshotStoreProvider.overrideWithValue(snapshots ?? MemorySnapshotStore()),
  routingCacheStoreProvider.overrideWithValue(MemoryRoutingCacheStore()),
  routingEngineProvider.overrideWithValue(
    routingEngine ?? const StraightLineRoutingEngine(),
  ),
  routingDebounceProvider.overrideWithValue(Duration.zero),
  mockLocationProvider.overrideWithValue(mock ?? FakeMockLocationProvider()),
  backgroundRunnerProvider.overrideWithValue(
    background ?? FakeBackgroundRunner(),
  ),
  isAndroidProvider.overrideWithValue(true),
];
