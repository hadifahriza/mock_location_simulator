import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mock_location_simulator/core/geo/geo_math.dart';
import 'package:mock_location_simulator/data/storage/memory_storage.dart';
import 'package:mock_location_simulator/domain/entities/geo_point.dart';
import 'package:mock_location_simulator/domain/entities/routed_path.dart';
import 'package:mock_location_simulator/domain/entities/sim_route.dart';
import 'package:mock_location_simulator/domain/entities/simulation_state.dart';
import 'package:mock_location_simulator/domain/entities/waypoint.dart';
import 'package:mock_location_simulator/domain/services/background_runner.dart';
import 'package:mock_location_simulator/presentation/controllers/simulation_controller.dart';

import '../helpers/fakes.dart';

void main() {
  const a = GeoPoint(-6.2, 106.8);
  final b = GeoMath.destination(a, 0, 2000);
  final route = SimRoute(
    id: 'r',
    name: 'Test',
    vehicleId: 'car',
    createdAt: DateTime.utc(2026),
    waypoints: [
      Waypoint(id: '1', name: 'A', lat: a.lat, lng: a.lng),
      Waypoint(id: '2', name: 'B', lat: b.lat, lng: b.lng),
    ],
  );
  final path = RoutedPath.fromPoints([a, b]);

  late FakeMockLocationProvider mock;
  late FakeBackgroundRunner background;
  late MemorySnapshotStore snapshots;
  late ProviderContainer container;

  ProviderContainer create({FakeMockLocationProvider? provider}) {
    mock = provider ?? FakeMockLocationProvider();
    background = FakeBackgroundRunner();
    snapshots = MemorySnapshotStore();
    final c = ProviderContainer(
      overrides: testOverrides(
        mock: mock,
        background: background,
        snapshots: snapshots,
      ),
    );
    addTearDown(c.dispose);
    return c;
  }

  test(
    'start registers providers, starts the service and pushes a fix',
    () async {
      container = create();
      final sim = container.read(simulationControllerProvider.notifier);
      await sim.start(route, path);

      final state = container.read(simulationControllerProvider);
      expect(state.sim.status, SimulationStatus.running);
      expect(state.delivery, DeliveryStatus.delivering);
      expect(mock.started, isTrue);
      expect(background.running, isTrue);
      expect(mock.pushed, isNotEmpty);
      expect(snapshots.load(), isNotNull);
      await sim.stop();
    },
  );

  test(
    'stop removes test providers, stops the service and clears state',
    () async {
      container = create();
      final sim = container.read(simulationControllerProvider.notifier);
      await sim.start(route, path);
      await sim.stop();

      expect(mock.started, isFalse);
      expect(mock.stopCalls, greaterThan(0));
      expect(background.running, isFalse);
      expect(snapshots.load(), isNull);
      expect(
        container.read(simulationControllerProvider).sim.status,
        SimulationStatus.stopped,
      );
    },
  );

  test(
    'a SecurityException becomes a readable error, simulation continues',
    () async {
      container = create(provider: FakeMockLocationProvider(failStart: true));
      final sim = container.read(simulationControllerProvider.notifier);
      await sim.start(route, path);

      final state = container.read(simulationControllerProvider);
      expect(state.delivery, DeliveryStatus.failed);
      expect(state.error, 'not the mock app');
      expect(state.sim.status, SimulationStatus.running);
      await sim.stop();
    },
  );

  test('notification actions pause and stop the simulation', () async {
    container = create();
    final sim = container.read(simulationControllerProvider.notifier);
    await sim.start(route, path);

    background.controller.add(BackgroundAction.pause);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(simulationControllerProvider).sim.status,
      SimulationStatus.paused,
    );

    background.controller.add(BackgroundAction.stop);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      container.read(simulationControllerProvider).sim.status,
      SimulationStatus.stopped,
    );
    expect(mock.started, isFalse);
  });

  test('a saved snapshot is restored paused after a process restart', () async {
    container = create();
    await container
        .read(simulationControllerProvider.notifier)
        .start(route, path);
    final saved = snapshots.load()!;
    await container.read(simulationControllerProvider.notifier).stop();

    // Simulate a fresh process with the snapshot still on disk.
    final store = MemorySnapshotStore();
    await store.save(saved);
    final fresh = ProviderContainer(overrides: testOverrides(snapshots: store));
    addTearDown(fresh.dispose);
    final sim = fresh.read(simulationControllerProvider.notifier);
    expect(sim.hasPendingRestore, isTrue);
    expect(sim.pendingRestoreName, 'Test');
    expect(await sim.restorePending(), isTrue);
    expect(
      fresh.read(simulationControllerProvider).sim.status,
      SimulationStatus.paused,
    );
  });
}
