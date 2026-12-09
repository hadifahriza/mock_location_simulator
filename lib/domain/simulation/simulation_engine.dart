import 'dart:math' as math;

import '../../core/geo/geo_math.dart';
import '../entities/geo_point.dart';
import '../entities/simulation_state.dart';
import '../entities/vehicle.dart';
import '../entities/waypoint.dart';
import '../services/mock_location_provider.dart';
import 'polyline_track.dart';
import 'speed_model.dart';

/// A place along the track where the simulated device waits.
class StopPoint {
  /// Creates a stop [distanceM] meters from the start of the track.
  const StopPoint({
    required this.distanceM,
    required this.pauseSeconds,
    required this.name,
  });

  /// Position along the track in meters.
  final double distanceM;

  /// How long to wait, in seconds. Always greater than zero.
  final int pauseSeconds;

  /// Waypoint name shown while waiting.
  final String name;
}

/// Noise options applied to each published fix.
class NoiseOptions {
  /// Creates noise options.
  const NoiseOptions({
    this.jitterEnabled = false,
    this.jitterMeters = 2,
    this.accuracyNoiseEnabled = false,
    this.baseAccuracyM = 4,
  });

  /// Offsets each fix by a random Gaussian amount.
  final bool jitterEnabled;

  /// Standard deviation of the jitter in meters.
  final double jitterMeters;

  /// Varies the reported accuracy radius between fixes.
  final bool accuracyNoiseEnabled;

  /// Accuracy reported when noise is off, and the lower bound when it is on.
  final double baseAccuracyM;
}

/// Generates simulated positions along a [PolylineTrack].
///
/// The engine is pure Dart and does no I/O or timing of its own: callers
/// drive it with [tick] (once per second in the app, many times instantly in
/// tests). That keeps the algorithm deterministic under a seeded [math.Random]
/// and independent of Flutter. See `docs/SIMULATION_ALGORITHM.md`.
class SimulationEngine {
  /// Creates an engine for [track] driven like [vehicle].
  SimulationEngine({
    required this.track,
    required this.vehicle,
    List<StopPoint> stops = const [],
    this.noise = const NoiseOptions(),
    math.Random? random,
    this._loop = false,
    this._playbackSpeed = 1,
  }) : stops = List.unmodifiable(
         [...stops]..sort((a, b) => a.distanceM.compareTo(b.distanceM)),
       ),
       _random = random ?? math.Random() {
    _targetMps = SpeedModel.randomCruiseMps(vehicle, _random);
    _secondsToRetarget = _nextRetargetInterval();
    _publish();
  }

  /// Convenience constructor that turns waypoint pauses into [StopPoint]s by
  /// projecting each waypoint onto [track] in order.
  factory SimulationEngine.forWaypoints({
    required PolylineTrack track,
    required Vehicle vehicle,
    required List<Waypoint> waypoints,
    NoiseOptions noise = const NoiseOptions(),
    math.Random? random,
    bool loop = false,
    double playbackSpeed = 1,
  }) => SimulationEngine(
    track: track,
    vehicle: vehicle,
    stops: stopsForWaypoints(track, waypoints),
    noise: noise,
    random: random,
    loop: loop,
    playbackSpeed: playbackSpeed,
  );

  /// Projects [waypoints] with a pause onto [track].
  ///
  /// Waypoints are projected in order and each search starts where the
  /// previous one ended, so a route that revisits a place stops there at the
  /// right time.
  static List<StopPoint> stopsForWaypoints(
    PolylineTrack track,
    List<Waypoint> waypoints,
  ) {
    final result = <StopPoint>[];
    var from = 0.0;
    for (var i = 0; i < waypoints.length; i++) {
      final w = waypoints[i];
      final along = i == 0
          ? 0.0
          : (i == waypoints.length - 1
                ? track.lengthM
                : track.projectForward(w.point, fromDistanceM: from));
      from = along;
      if (w.pauseSeconds > 0) {
        result.add(
          StopPoint(
            distanceM: along,
            pauseSeconds: w.pauseSeconds,
            name: w.name,
          ),
        );
      }
    }
    return result;
  }

  /// Geometry being followed.
  final PolylineTrack track;

  /// Vehicle that sets speed range and acceleration.
  final Vehicle vehicle;

  /// Stops sorted by distance.
  final List<StopPoint> stops;

  /// Noise applied to published fixes.
  final NoiseOptions noise;

  final math.Random _random;
  bool _loop;
  double _playbackSpeed;

  SimulationStatus _status = SimulationStatus.idle;
  double _distanceM = 0;
  double _speedMps = 0;
  double _targetMps = 0;
  double _secondsToRetarget = 0;
  double _dwellRemainingS = 0;
  String? _dwellName;
  int _nextStopIndex = 0;
  int _loopCount = 0;
  bool _completed = false;
  double _heading = 0;

  late SimulationState _state;
  late MockFix _fix;

  /// Latest published state.
  SimulationState get state => _state;

  /// Latest fix to deliver to the OS, including noise.
  MockFix get currentFix => _fix;

  /// True position on the track, without jitter.
  GeoPoint get truePosition => track.positionAt(_distanceM);

  /// Starts or restarts from the beginning of the track.
  void start() {
    _distanceM = 0;
    _speedMps = 0;
    _dwellRemainingS = 0;
    _dwellName = null;
    _nextStopIndex = 0;
    _loopCount = 0;
    _completed = false;
    _status = SimulationStatus.running;
    _publish();
  }

  /// Pauses a running simulation. The last position keeps being published.
  void pause() {
    if (_status != SimulationStatus.running) return;
    _status = SimulationStatus.paused;
    _speedMps = 0;
    _publish();
  }

  /// Resumes a paused simulation.
  void resume() {
    if (_status != SimulationStatus.paused) return;
    _status = SimulationStatus.running;
    _publish();
  }

  /// Stops the simulation. [tick] has no effect afterwards until [start].
  void stop() {
    _status = SimulationStatus.stopped;
    _speedMps = 0;
    _publish();
  }

  /// Sets the playback multiplier, for example 0.5, 1 or 2.
  set playbackSpeed(double value) {
    _playbackSpeed = value.clamp(0.1, 10.0);
    _publish();
  }

  /// Turns looping on or off.
  set loop(bool value) {
    _loop = value;
    _publish();
  }

  /// Advances the simulation by [realDtSeconds] of wall-clock time and
  /// returns the new state.
  ///
  /// Simulated time is `realDtSeconds × playbackSpeed`. It is integrated in
  /// steps of at most one second so 2x playback behaves exactly like two 1x
  /// ticks: braking and cornering do not get coarser at higher speeds.
  SimulationState tick(double realDtSeconds) {
    if (_status != SimulationStatus.running) return _state;
    var remaining = realDtSeconds * _playbackSpeed;
    while (remaining > 1e-9 && _status == SimulationStatus.running) {
      final step = math.min(1.0, remaining);
      _step(step);
      remaining -= step;
    }
    _publish();
    return _state;
  }

  void _step(double dt) {
    if (_dwellRemainingS > 0) {
      _dwellRemainingS = math.max(0, _dwellRemainingS - dt);
      _speedMps = 0;
      if (_dwellRemainingS == 0) _dwellName = null;
      return;
    }

    _secondsToRetarget -= dt;
    if (_secondsToRetarget <= 0) {
      _targetMps = SpeedModel.randomCruiseMps(vehicle, _random);
      _secondsToRetarget = _nextRetargetInterval();
    }

    var limit = _targetMps;

    // Look further ahead at higher speeds so there is room to brake.
    final lookahead = (_speedMps * 4).clamp(15.0, 80.0);
    final turn = track.maxTurnAhead(_distanceM, lookahead);
    limit = math.min(limit, SpeedModel.cornerSpeedLimitMps(vehicle, turn));

    final stopAt = _nextHaltDistance();
    if (stopAt != null) {
      limit = math.min(
        limit,
        SpeedModel.brakingLimitMps(
          stopAt - _distanceM,
          vehicle.decelerationMps2,
        ),
      );
    }

    _speedMps = SpeedModel.approach(_speedMps, limit, vehicle, dt);
    final next = _distanceM + _speedMps * dt;

    final stop = _nextStopIndex < stops.length ? stops[_nextStopIndex] : null;
    if (stop != null && next >= stop.distanceM) {
      // Snap onto the stop. Any leftover fraction of this step is dropped;
      // at most one second, which is invisible to the user.
      _distanceM = stop.distanceM;
      _speedMps = 0;
      _dwellRemainingS = stop.pauseSeconds.toDouble();
      _dwellName = stop.name;
      _nextStopIndex++;
      return;
    }

    if (next >= track.lengthM) {
      if (_loop) {
        _distanceM = 0;
        _nextStopIndex = 0;
        _loopCount++;
      } else {
        _distanceM = track.lengthM;
        _speedMps = 0;
        _status = SimulationStatus.stopped;
        _completed = true;
      }
      return;
    }

    _distanceM = next;
  }

  /// Distance where the vehicle must be stationary next: the next stop with
  /// a pause, or the end of the track when not looping.
  double? _nextHaltDistance() {
    if (_nextStopIndex < stops.length) return stops[_nextStopIndex].distanceM;
    return _loop ? null : track.lengthM;
  }

  double _nextRetargetInterval() => 8 + _random.nextDouble() * 12;

  /// Standard normal sample via the Box–Muller transform.
  double _gaussian() {
    final u1 = math.max(_random.nextDouble(), 1e-12);
    final u2 = _random.nextDouble();
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }

  void _publish() {
    final truePos = track.positionAt(_distanceM);
    // Only update heading while moving; a stationary device keeps its last
    // heading instead of snapping to the polyline direction.
    if (_speedMps > 0.1 || _status == SimulationStatus.idle) {
      _heading = track.headingAt(_distanceM);
    }

    var published = truePos;
    if (noise.jitterEnabled && noise.jitterMeters > 0) {
      published = GeoMath.offset(
        truePos,
        _gaussian() * noise.jitterMeters,
        _gaussian() * noise.jitterMeters,
      );
    }
    final accuracy = noise.accuracyNoiseEnabled
        ? noise.baseAccuracyM + _gaussian().abs() * 1.5
        : noise.baseAccuracyM;

    final total = track.lengthM;
    final effectiveMps = _speedMps * _playbackSpeed;
    _state = SimulationState(
      status: _status,
      currentLat: published.lat,
      currentLng: published.lng,
      heading: _heading,
      speedKmh: effectiveMps * 3.6,
      distanceTraveledM: _distanceM,
      progressPercent: total == 0 ? 100 : (_distanceM / total * 100),
      totalDistanceM: total,
      etaSeconds: _etaSeconds(),
      accuracyM: accuracy,
      playbackSpeed: _playbackSpeed,
      loop: _loop,
      loopCount: _loopCount,
      dwellRemainingS: _dwellRemainingS,
      dwellWaypointName: _dwellName,
      completed: _completed,
    );
    _fix = MockFix(
      lat: published.lat,
      lng: published.lng,
      bearingDeg: _heading,
      speedMps: effectiveMps,
      accuracyM: accuracy,
    );
  }

  /// Wall-clock seconds to the end of the current lap at the vehicle's
  /// average speed, plus remaining pauses, divided by playback speed.
  double _etaSeconds() {
    final remaining = math.max(0.0, track.lengthM - _distanceM);
    var pauses = _dwellRemainingS;
    for (var i = _nextStopIndex; i < stops.length; i++) {
      pauses += stops[i].pauseSeconds;
    }
    return (remaining / vehicle.averageSpeedMps + pauses) / _playbackSpeed;
  }

  /// Serializable engine state, for restoring after a process kill.
  Map<String, dynamic> toSnapshot() => {
    'status': _status.name,
    'distanceM': _distanceM,
    'speedMps': _speedMps,
    'dwellRemainingS': _dwellRemainingS,
    'dwellName': _dwellName,
    'nextStopIndex': _nextStopIndex,
    'loopCount': _loopCount,
    'loop': _loop,
    'playbackSpeed': _playbackSpeed,
    'heading': _heading,
  };

  /// Restores state saved by [toSnapshot]. The engine comes back paused so a
  /// restored simulation never moves until the user confirms.
  void restoreSnapshot(Map<String, dynamic> s) {
    _distanceM = ((s['distanceM'] as num?)?.toDouble() ?? 0).clamp(
      0.0,
      track.lengthM,
    );
    _speedMps = 0;
    _dwellRemainingS = (s['dwellRemainingS'] as num?)?.toDouble() ?? 0;
    _dwellName = s['dwellName'] as String?;
    _nextStopIndex = (s['nextStopIndex'] as num?)?.toInt() ?? 0;
    _loopCount = (s['loopCount'] as num?)?.toInt() ?? 0;
    _loop = s['loop'] as bool? ?? _loop;
    _playbackSpeed = (s['playbackSpeed'] as num?)?.toDouble() ?? _playbackSpeed;
    _heading = (s['heading'] as num?)?.toDouble() ?? 0;
    _completed = false;
    _status = SimulationStatus.paused;
    _publish();
  }
}
