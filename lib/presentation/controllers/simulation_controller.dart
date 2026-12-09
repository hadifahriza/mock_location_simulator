import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/geo_point.dart';
import '../../domain/entities/routed_path.dart';
import '../../domain/entities/sim_route.dart';
import '../../domain/entities/simulation_state.dart';
import '../../domain/entities/vehicle.dart';
import '../../domain/services/background_runner.dart';
import '../../domain/services/mock_location_provider.dart';
import '../../domain/simulation/polyline_track.dart';
import '../../domain/simulation/simulation_engine.dart';
import '../format.dart';
import '../providers.dart';

/// Whether fixes are reaching the operating system.
enum DeliveryStatus {
  /// No simulation, or not started yet.
  inactive,

  /// Fixes are delivered to Android's test providers.
  delivering,

  /// The platform cannot mock locations (iOS); the simulation is in-app only.
  unsupported,

  /// Delivery failed; see [SimulationViewState.error].
  failed,
}

/// Everything the simulation UI needs.
class SimulationViewState {
  /// Creates a view state.
  const SimulationViewState({
    this.sim = SimulationState.idle,
    this.route,
    this.path = const [],
    this.delivery = DeliveryStatus.inactive,
    this.error,
  });

  /// Latest engine output.
  final SimulationState sim;

  /// Route being simulated.
  final SimRoute? route;

  /// Polyline being followed.
  final List<GeoPoint> path;

  /// Delivery status of mock fixes.
  final DeliveryStatus delivery;

  /// User-facing error, for example when the app is not the mock app.
  final String? error;

  /// Returns a copy with the given fields replaced.
  SimulationViewState copyWith({
    SimulationState? sim,
    SimRoute? route,
    List<GeoPoint>? path,
    DeliveryStatus? delivery,
    String? error,
    bool clearError = false,
  }) => SimulationViewState(
    sim: sim ?? this.sim,
    route: route ?? this.route,
    path: path ?? this.path,
    delivery: delivery ?? this.delivery,
    error: clearError ? null : (error ?? this.error),
  );
}

/// The single simulation controller for the app.
///
/// It is not auto-disposed: it lives as long as the Flutter engine, which on
/// Android is cached by the Application and kept alive by the foreground
/// service. That is what lets the simulation continue with the screen off.
final simulationControllerProvider =
    NotifierProvider<SimulationController, SimulationViewState>(
      SimulationController.new,
    );

/// Drives a [SimulationEngine] with a one-second timer, delivers each fix to
/// the [MockLocationProvider], keeps the [BackgroundRunner] notification up
/// to date, and persists a snapshot for crash recovery.
class SimulationController extends Notifier<SimulationViewState> {
  SimulationEngine? _engine;
  RoutedPath? _routedPath;
  Timer? _timer;
  final _clock = Stopwatch();
  int _tickCount = 0;
  bool _platformActive = false;
  StreamSubscription<BackgroundAction>? _actionSub;

  /// Snapshot found at startup, if the previous process died mid-simulation.
  Map<String, dynamic>? _pendingRestore;

  /// Saves a snapshot every this many ticks. Frequent enough to lose at
  /// most a few seconds of progress, rare enough to avoid disk churn.
  static const _persistEvery = 5;

  @override
  SimulationViewState build() {
    _actionSub = ref.read(backgroundRunnerProvider).actions.listen((a) {
      switch (a) {
        case BackgroundAction.pause:
          pause();
        case BackgroundAction.resume:
          resume();
        case BackgroundAction.stop:
          stop();
      }
    });
    ref.onDispose(() {
      _timer?.cancel();
      _actionSub?.cancel();
    });
    _pendingRestore = ref.read(snapshotStoreProvider).load();
    return const SimulationViewState();
  }

  /// The running engine, exposed for tests.
  SimulationEngine? get engine => _engine;

  /// Whether a snapshot from a killed process can be restored.
  bool get hasPendingRestore => _pendingRestore != null && _engine == null;

  /// Name of the route in the pending snapshot.
  String? get pendingRestoreName =>
      (_pendingRestore?['route'] as Map?)?['name'] as String?;

  /// Starts simulating [route] along [path] from the beginning.
  Future<void> start(SimRoute route, RoutedPath path) async {
    await stop();
    final settings = ref.read(settingsProvider);
    final track = PolylineTrack(path.points);
    final engine = SimulationEngine.forWaypoints(
      track: track,
      vehicle: Vehicles.byId(route.vehicleId),
      waypoints: route.waypoints,
      noise: NoiseOptions(
        jitterEnabled: settings.jitterEnabled,
        jitterMeters: settings.jitterMeters,
        accuracyNoiseEnabled: settings.accuracyNoiseEnabled,
      ),
      loop: state.sim.loop,
      playbackSpeed: settings.defaultPlaybackSpeed,
    );
    engine.start();
    _engine = engine;
    _routedPath = path;
    _pendingRestore = null;
    state = SimulationViewState(
      sim: engine.state,
      route: route,
      path: track.points,
    );
    await _activatePlatform();
    _startTimer();
    await _persist();
  }

  /// Restores the snapshot left by a killed process. The simulation comes
  /// back paused; call [resume] to continue.
  Future<bool> restorePending() async {
    final snap = _pendingRestore;
    _pendingRestore = null;
    if (snap == null) return false;
    try {
      final route = SimRoute.fromJson(
        Map<String, dynamic>.from(snap['route'] as Map),
      );
      final path = RoutedPath.fromJson(
        Map<String, dynamic>.from(snap['path'] as Map),
      );
      final settings = ref.read(settingsProvider);
      final track = PolylineTrack(path.points);
      final engine = SimulationEngine.forWaypoints(
        track: track,
        vehicle: Vehicles.byId(route.vehicleId),
        waypoints: route.waypoints,
        noise: NoiseOptions(
          jitterEnabled: settings.jitterEnabled,
          jitterMeters: settings.jitterMeters,
          accuracyNoiseEnabled: settings.accuracyNoiseEnabled,
        ),
      )..restoreSnapshot(Map<String, dynamic>.from(snap['engine'] as Map));
      _engine = engine;
      _routedPath = path;
      state = SimulationViewState(
        sim: engine.state,
        route: route,
        path: track.points,
      );
      return true;
    } catch (_) {
      await ref.read(snapshotStoreProvider).clear();
      return false;
    }
  }

  /// Discards the pending snapshot and makes sure no provider is left over.
  Future<void> discardPending() async {
    _pendingRestore = null;
    await ref.read(snapshotStoreProvider).clear();
    await _safe(() => ref.read(mockLocationProvider).stop());
  }

  /// Pauses movement. The last position keeps being published.
  void pause() {
    _engine?.pause();
    _publish();
    unawaited(_persist());
  }

  /// Resumes after [pause] or after [restorePending].
  Future<void> resume() async {
    final engine = _engine;
    if (engine == null) return;
    if (!_platformActive) await _activatePlatform();
    engine.resume();
    _startTimer();
    _publish();
  }

  /// Sets the playback multiplier (0.5, 1 or 2).
  void setPlaybackSpeed(double speed) {
    _engine?.playbackSpeed = speed;
    _publish();
  }

  /// Turns looping on or off. Also remembered for the next start.
  void setLoop(bool loop) {
    final engine = _engine;
    if (engine != null) {
      engine.loop = loop;
      _publish();
    } else {
      state = state.copyWith(sim: state.sim.copyWith(loop: loop));
    }
  }

  /// Restarts the current route from the beginning.
  Future<void> restart() async {
    final route = state.route, path = _routedPath;
    if (route != null && path != null) await start(route, path);
  }

  /// Stops the simulation and removes every trace of it: test providers,
  /// foreground service, wake lock and snapshot.
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _clock
      ..stop()
      ..reset();
    final engine = _engine;
    if (engine != null && engine.state.status != SimulationStatus.stopped) {
      engine.stop();
    }
    if (_platformActive) {
      _platformActive = false;
      await _safe(() => ref.read(mockLocationProvider).stop());
      await _safe(() => ref.read(backgroundRunnerProvider).stop());
    }
    await ref.read(snapshotStoreProvider).clear();
    if (!ref.mounted) return;
    if (engine != null) {
      state = state.copyWith(
        sim: engine.state,
        delivery: DeliveryStatus.inactive,
      );
    }
  }

  /// Registers test providers and starts the foreground service.
  Future<void> _activatePlatform() async {
    final provider = ref.read(mockLocationProvider);
    DeliveryStatus delivery;
    String? error;
    try {
      final readiness = await provider.checkReadiness();
      if (!readiness.supported) {
        delivery = DeliveryStatus.unsupported;
      } else {
        await provider.start();
        delivery = DeliveryStatus.delivering;
      }
    } on MockLocationException catch (e) {
      delivery = DeliveryStatus.failed;
      error = e.message;
    } catch (e) {
      delivery = DeliveryStatus.failed;
      error = 'Could not start mock location: $e';
    }
    // Run the foreground service even when delivery failed: the simulation
    // still runs in-app, and the user may fix the setup and restart.
    await _safe(
      () => ref
          .read(backgroundRunnerProvider)
          .start(title: _notificationTitle(), text: _notificationText()),
    );
    _platformActive = true;
    if (!ref.mounted) return;
    state = state.copyWith(
      delivery: delivery,
      error: error,
      clearError: error == null,
    );
    await _deliver();
  }

  void _startTimer() {
    _timer?.cancel();
    _clock
      ..reset()
      ..start();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void _onTick() {
    final engine = _engine;
    if (engine == null) return;
    // Measure real elapsed time instead of assuming exactly one second:
    // timers drift, and under Doze they may fire late even with a wake lock.
    final dt = (_clock.elapsedMicroseconds / 1e6).clamp(0.0, 10.0);
    _clock
      ..reset()
      ..start();
    engine.tick(dt);
    _tickCount++;
    _publish();
    // Keep publishing while paused so other apps do not treat the location
    // as stale and fall back to a real provider.
    unawaited(_deliver());

    if (engine.state.status == SimulationStatus.stopped) {
      // Reached the destination.
      unawaited(stop());
      return;
    }
    if (_tickCount % _persistEvery == 0) unawaited(_persist());
  }

  void _publish() {
    final engine = _engine;
    if (engine == null || !ref.mounted) return;
    state = state.copyWith(sim: engine.state);
    if (_platformActive) {
      unawaited(
        _safe(
          () => ref
              .read(backgroundRunnerProvider)
              .update(
                title: _notificationTitle(),
                text: _notificationText(),
                paused: engine.state.status == SimulationStatus.paused,
              ),
        ),
      );
    }
  }

  Future<void> _deliver() async {
    final engine = _engine;
    if (engine == null || state.delivery != DeliveryStatus.delivering) return;
    try {
      await ref.read(mockLocationProvider).push(engine.currentFix);
    } on MockLocationException catch (e) {
      // For example the user deselected the mock app mid-run.
      if (!ref.mounted) return;
      state = state.copyWith(delivery: DeliveryStatus.failed, error: e.message);
    }
  }

  Future<void> _persist() async {
    final engine = _engine, route = state.route, path = _routedPath;
    if (engine == null || route == null || path == null) return;
    if (!engine.state.isActive) return;
    await ref.read(snapshotStoreProvider).save({
      'version': 1,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
      'route': route.toJson(),
      'path': path.toJson(),
      'engine': engine.toSnapshot(),
    });
  }

  String _notificationTitle() {
    final s = _engine?.state;
    final name = state.route?.name ?? 'Route';
    return switch (s?.status) {
      SimulationStatus.paused => 'Paused: $name',
      _ => 'Simulating: $name',
    };
  }

  String _notificationText() {
    final s = _engine?.state;
    if (s == null) return '';
    final vehicle = Vehicles.byId(state.route?.vehicleId ?? 'car').label;
    final dwell = s.dwellRemainingS > 0
        ? ' · waiting ${Fmt.seconds(s.dwellRemainingS)}'
        : '';
    return '$vehicle · ${Fmt.speed(s.speedKmh)} · '
        '${Fmt.distance(s.distanceTraveledM)} of ${Fmt.distance(s.totalDistanceM)} '
        '(${s.progressPercent.toStringAsFixed(0)}%) · ETA ${Fmt.seconds(s.etaSeconds)}$dwell';
  }

  /// Runs a platform call, ignoring failures that must not crash cleanup.
  Future<void> _safe(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {}
  }
}
