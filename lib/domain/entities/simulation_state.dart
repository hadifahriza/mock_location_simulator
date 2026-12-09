/// Lifecycle status of a simulation. See the state machine diagram in
/// `docs/ARCHITECTURE.md`.
enum SimulationStatus {
  /// No simulation has been started, or it was reset.
  idle,

  /// The position advances every tick.
  running,

  /// The user paused; the last position is still published.
  paused,

  /// The simulation ended, either by the user or by reaching the destination.
  stopped,
}

/// A snapshot of the simulation published to the UI and the notification.
class SimulationState {
  /// Creates a state snapshot.
  const SimulationState({
    required this.status,
    required this.currentLat,
    required this.currentLng,
    required this.heading,
    required this.speedKmh,
    required this.distanceTraveledM,
    required this.progressPercent,
    this.totalDistanceM = 0,
    this.etaSeconds = 0,
    this.accuracyM = 5,
    this.playbackSpeed = 1,
    this.loop = false,
    this.loopCount = 0,
    this.dwellRemainingS = 0,
    this.dwellWaypointName,
    this.completed = false,
  });

  /// The initial, empty state.
  static const idle = SimulationState(
    status: SimulationStatus.idle,
    currentLat: 0,
    currentLng: 0,
    heading: 0,
    speedKmh: 0,
    distanceTraveledM: 0,
    progressPercent: 0,
  );

  /// Current status.
  final SimulationStatus status;

  /// Published latitude, including jitter when enabled.
  final double currentLat;

  /// Published longitude, including jitter when enabled.
  final double currentLng;

  /// Direction of travel in degrees clockwise from north, `[0, 360)`.
  final double heading;

  /// Current speed in km/h.
  final double speedKmh;

  /// Distance covered along the route in the current lap, in meters.
  final double distanceTraveledM;

  /// Progress through the current lap, `0..100`.
  final double progressPercent;

  /// Route length in meters.
  final double totalDistanceM;

  /// Estimated wall-clock seconds until arrival, accounting for playback
  /// speed and remaining waypoint pauses.
  final double etaSeconds;

  /// Horizontal accuracy radius reported to the OS, in meters.
  final double accuracyM;

  /// Playback multiplier: 0.5, 1 or 2.
  final double playbackSpeed;

  /// Whether the route restarts from the beginning when it ends.
  final bool loop;

  /// How many full laps were completed while looping.
  final int loopCount;

  /// Seconds left to wait at the current waypoint, or `0` when moving.
  final double dwellRemainingS;

  /// Name of the waypoint being waited at, when [dwellRemainingS] > 0.
  final String? dwellWaypointName;

  /// True when the simulation stopped because it reached the destination.
  final bool completed;

  /// Distance left in the current lap, in meters.
  double get remainingDistanceM =>
      (totalDistanceM - distanceTraveledM).clamp(0, double.infinity);

  /// Whether a simulation is in progress (running or paused).
  bool get isActive =>
      status == SimulationStatus.running || status == SimulationStatus.paused;

  /// Returns a copy with the given fields replaced. Pass
  /// [clearDwellWaypoint] to remove [dwellWaypointName].
  SimulationState copyWith({
    SimulationStatus? status,
    double? currentLat,
    double? currentLng,
    double? heading,
    double? speedKmh,
    double? distanceTraveledM,
    double? progressPercent,
    double? totalDistanceM,
    double? etaSeconds,
    double? accuracyM,
    double? playbackSpeed,
    bool? loop,
    int? loopCount,
    double? dwellRemainingS,
    String? dwellWaypointName,
    bool clearDwellWaypoint = false,
    bool? completed,
  }) => SimulationState(
    status: status ?? this.status,
    currentLat: currentLat ?? this.currentLat,
    currentLng: currentLng ?? this.currentLng,
    heading: heading ?? this.heading,
    speedKmh: speedKmh ?? this.speedKmh,
    distanceTraveledM: distanceTraveledM ?? this.distanceTraveledM,
    progressPercent: progressPercent ?? this.progressPercent,
    totalDistanceM: totalDistanceM ?? this.totalDistanceM,
    etaSeconds: etaSeconds ?? this.etaSeconds,
    accuracyM: accuracyM ?? this.accuracyM,
    playbackSpeed: playbackSpeed ?? this.playbackSpeed,
    loop: loop ?? this.loop,
    loopCount: loopCount ?? this.loopCount,
    dwellRemainingS: dwellRemainingS ?? this.dwellRemainingS,
    dwellWaypointName: clearDwellWaypoint
        ? null
        : (dwellWaypointName ?? this.dwellWaypointName),
    completed: completed ?? this.completed,
  );
}
